require "./ucsc_annotations"
require "./public_genes"

module D4Plot
  enum PublicIntervalKind
    Regulatory
    Repeats

    def table : String
      regulatory? ? "cCREregistry" : "rmsk"
    end

    def label : String
      D4Plot.t(regulatory? ? "annotation.regulatory" : "annotation.repeats")
    end

    def title : String
      "#{label} · #{regulatory? ? "ENCODE cCRE" : "RepeatMasker"} (UCSC)"
    end

    def supported?(genome : String?) : Bool
      genome == "hg38"
    end
  end

  record PublicInterval, chromosome : String, start1 : UInt32, end1 : UInt32,
    name : String, classification : String?, strand : String?, color : Int32, legend_class : String?

  class PublicIntervalTrack
    getter kind : PublicIntervalKind, intervals : Array(PublicInterval), notice : String?

    def initialize(@kind, @intervals = [] of PublicInterval, @notice = nil); end

    def self.fetch(kind : PublicIntervalKind, genome : String, region : Region, limit : Int32,
                   get : AnnotationHTTP::Getter) : self
      unless kind.supported?(genome)
        raise ArgumentError.new("Unsupported UCSC assembly #{genome} for #{kind.table}")
      end
      if region.length > PublicGenes::MAX_REGION_SIZE
        return new(kind, notice: D4Plot.t("annotation.interval_zoom"))
      end
      unless chromosome = UCSCAnnotations.chromosome(region.chromosome, genome)
        return new(kind, notice: D4Plot.t("annotation.public_chromosome_unsupported", chromosome: region.chromosome.inspect))
      end
      data = UCSCAnnotations.fetch(genome, kind.table, chromosome, region, limit + 1, get)
      return new(kind, notice: D4Plot.t("annotation.too_many", limit: limit)) if data.truncated? || data.entries.size > limit
      return new(kind, notice: D4Plot.t("annotation.no_overlap")) if data.entries.empty?

      intervals = data.entries.compact_map { |row| interval(kind, row.as_h, region.chromosome) }
      raise UCSC::ResponseError.new("No valid intervals in UCSC track #{kind.table}") if intervals.empty?
      new(kind, intervals)
    end

    private def self.interval(kind, fields, chromosome) : PublicInterval?
      regulatory = kind.regulatory?
      first = fields[regulatory ? "chromStart" : "genoStart"]?.try(&.raw.to_s.to_i64?)
      last = fields[regulatory ? "chromEnd" : "genoEnd"]?.try(&.raw.to_s.to_i64?)
      return unless first && last && 0 <= first < last <= UInt32::MAX
      name = fields[regulatory ? "name" : "repName"]?.try(&.as_s?) || kind.table
      strand = fields["strand"]?.try(&.as_s?)
      if regulatory
        classification = fields["cCRE_class"]?.try(&.as_s?)
        legend_class = classification
        # bigBed itemRgb (returned as "reserved") carries ENCODE's class colors.
        rgb = fields["reserved"]?.try(&.as_s?).try(&.split(',').map(&.to_u8?))
        color = if rgb && rgb.size == 3 && rgb.all?
                  rgb.reduce(0) { |value, channel| (value << 8) | channel.not_nil!.to_i }
                else
                  0x64748b
                end
      else
        group = fields["repClass"]?.try(&.as_s?)
        legend_class = group
        family = fields["repFamily"]?.try(&.as_s?)
        classification = [group, family].compact.uniq.join(" / ").presence
        color = case group
                when "SINE" then 0x548482
                when "LINE" then 0x596f94
                when "LTR"  then 0x827392
                when "DNA"  then 0xa17550
                when "RNA"  then 0xa85d78
                else             0x868b91
                end
      end
      PublicInterval.new(chromosome, (first + 1).to_u32, last.to_u32, name, classification, strand, color, legend_class)
    end
  end

  class PublicIntervalLoader < PublicTrackLoader(PublicIntervalTrack)
    def initialize(@kind : PublicIntervalKind, get : AnnotationHTTP::Getter = ->AnnotationHTTP.get(URI, String))
      super(get)
    end

    protected def fetch_track(request : PublicTrackRequest) : PublicIntervalTrack
      PublicIntervalTrack.fetch(@kind, request.genome, request.region, request.limit, @get)
    rescue ex
      PublicIntervalTrack.new(@kind, notice: "#{D4Plot.t("annotation.unavailable")} · #{ex.message || ex.class.name}")
    end
  end
end
