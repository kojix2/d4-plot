require "./ucsc_annotations"
require "./public_genes"

module D4Plot
  private CHM13_REPEAT_TABLE = "t2tRepeatMasker"

  enum PublicIntervalKind
    Regulatory
    Repeats

    def table(genome : String?) : String?
      case genome
      when "hg38" then regulatory? ? "cCREregistry" : "rmsk"
      when "hs1"  then CHM13_REPEAT_TABLE if repeats?
      end
    end

    def label : String
      D4Plot.t(regulatory? ? "annotation.regulatory" : "annotation.repeats")
    end

    def title : String
      "#{label} · #{regulatory? ? "ENCODE cCRE" : "RepeatMasker"} (UCSC)"
    end

    def supported?(genome : String?) : Bool
      !table(genome).nil?
    end
  end

  record PublicInterval, chromosome : String, start1 : UInt32, end1 : UInt32,
    name : String, classification : String?, strand : String?, color : Int32, legend_class : String?

  class PublicIntervalTrack
    getter kind : PublicIntervalKind, intervals : Array(PublicInterval), notice : String?

    def initialize(@kind, @intervals = [] of PublicInterval, @notice = nil); end

    def self.fetch(kind : PublicIntervalKind, genome : String, region : Region, limit : Int32,
                   get : AnnotationHTTP::Getter) : self
      unless table = kind.table(genome)
        raise ArgumentError.new("Unsupported UCSC assembly #{genome} for #{kind}")
      end
      if region.length > PublicGenes::MAX_REGION_SIZE
        return new(kind, notice: D4Plot.t("annotation.interval_zoom"))
      end
      unless chromosome = UCSCAnnotations.chromosome(region.chromosome, genome)
        return new(kind, notice: D4Plot.t("annotation.public_chromosome_unsupported", chromosome: region.chromosome.inspect))
      end
      data = UCSCAnnotations.fetch(genome, table, chromosome, region, limit + 1, get)
      return new(kind, notice: D4Plot.t("annotation.too_many", limit: limit)) if data.truncated? || data.entries.size > limit
      return new(kind, notice: D4Plot.t("annotation.no_overlap")) if data.entries.empty?

      from_entries(kind, table, region, limit, data.entries)
    end

    private def self.from_entries(kind : PublicIntervalKind, table : String, region : Region, limit : Int32, entries : Array(JSON::Any)) : self
      joined = table == CHM13_REPEAT_TABLE
      intervals = if joined
                    entries.flat_map { |row| joined_repeat(row.as_h, region.chromosome) }
                  else
                    entries.compact_map { |row| interval(kind, row.as_h, region.chromosome, table) }
                  end
      raise UCSC::ResponseError.new("No valid intervals in UCSC track #{table}") if intervals.empty?

      if joined
        # A bigRmsk row can overlap the query through unaligned ends or gaps.
        intervals.select! { |item| item.start1 <= region.end1 && item.end1 >= region.start1 }
        return new(kind, notice: D4Plot.t("annotation.no_overlap")) if intervals.empty?
        return new(kind, notice: D4Plot.t("annotation.too_many", limit: limit)) if intervals.size > limit
      end
      new(kind, intervals)
    end

    private def self.interval(kind : PublicIntervalKind, fields : Hash(String, JSON::Any),
                              chromosome : String, table : String) : PublicInterval?
      regulatory = kind.regulatory?
      return unless span = boundaries(fields, regulatory ? "chromStart" : "genoStart", regulatory ? "chromEnd" : "genoEnd")
      first, last = span
      name = fields[regulatory ? "name" : "repName"]?.try(&.as_s?) || table
      strand = fields["strand"]?.try(&.as_s?)
      if regulatory
        classification = fields["cCRE_class"]?.try(&.as_s?)
        # bigBed itemRgb (returned as "reserved") carries ENCODE's class colors.
        rgb = fields["reserved"]?.try(&.as_s?).try(&.split(',').map(&.to_u8?))
        color = if rgb && rgb.size == 3 && (red = rgb[0]) && (green = rgb[1]) && (blue = rgb[2])
                  (red.to_i << 16) | (green.to_i << 8) | blue.to_i
                else
                  0x64748b
                end
        PublicInterval.new(chromosome, (first + 1).to_u32, last.to_u32, name, classification, strand, color, classification)
      else
        group = fields["repClass"]?.try(&.as_s?)
        family = fields["repFamily"]?.try(&.as_s?)
        repeat(chromosome, first, last, name, group, family, strand)
      end
    end

    private def self.joined_repeat(fields : Hash(String, JSON::Any), chromosome : String) : Array(PublicInterval)
      fragments = [] of PublicInterval
      return fragments unless span = boundaries(fields, "chromStart", "chromEnd")
      first, last = span
      starts = fields["blockStarts"]?.try(&.as_s?).try(&.rchop(",").split(','))
      sizes = fields["blockSizes"]?.try(&.as_s?).try(&.rchop(",").split(','))
      count = fields["blockCount"]?.try(&.raw.to_s.to_i?)
      return fragments unless starts && sizes && starts.size == sizes.size && starts.size == count

      label = fields["name"]?.try(&.as_s?) || CHM13_REPEAT_TABLE
      name, _, classes = label.partition('#')
      group, _, family = classes.partition('/')
      strand = fields["strand"]?.try(&.as_s?)
      starts.each_with_index do |start, index|
        offset = start.to_i64?
        length = sizes[index].to_i64?
        # A start of -1 represents an unaligned segment of the repeat model.
        next unless offset && length && 0 <= offset < last - first && 0 < length <= last - first - offset
        fragments << repeat(chromosome, first + offset, first + offset + length, name, group.presence, family.presence, strand)
      end
      fragments
    end

    private def self.boundaries(fields, start_key, end_key) : Tuple(Int64, Int64)?
      first = fields[start_key]?.try(&.raw.to_s.to_i64?)
      last = fields[end_key]?.try(&.raw.to_s.to_i64?)
      {first, last} if first && last && 0 <= first < last <= UInt32::MAX
    end

    private def self.repeat(chromosome, first, last, name, group, family, strand) : PublicInterval
      classification = [group, family].compact.uniq!.join(" / ").presence
      color = case group
              when "SINE"           then 0x548482
              when "LINE"           then 0x596f94
              when "LTR"            then 0x827392
              when "DNA"            then 0xa17550
              when "RNA"            then 0xa85d78
              when "Low_complexity" then 0x727747
              else                       0x868b91
              end
      PublicInterval.new(chromosome, (first + 1).to_u32, last.to_u32, name, classification, strand, color, group)
    end
  end

  class PublicIntervalLoader < PublicTrackLoader(PublicIntervalTrack)
    def initialize(@kind : PublicIntervalKind, get : AnnotationHTTP::RequestGetter = ->AnnotationHTTP.get(URI, String, AnnotationHTTP::Cancellation))
      super(get)
    end

    protected def fetch_track(request : PublicTrackRequest, get : AnnotationHTTP::Getter) : PublicIntervalTrack
      PublicIntervalTrack.fetch(@kind, request.genome, request.region, request.limit, get)
    rescue ex : AnnotationHTTP::Cancelled
      raise ex
    rescue ex
      PublicIntervalTrack.new(@kind, notice: "#{D4Plot.t("annotation.unavailable")} · #{ex.message || ex.class.name}")
    end
  end
end
