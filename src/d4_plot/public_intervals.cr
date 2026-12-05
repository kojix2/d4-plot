require "./i18n"
require "./assembly_projection_route"

module D4Plot
  private UCSC_CCRE_TABLE   = "cCREregistry"
  private CHM13_FROM_GRCH38 = AssemblyProjectionRoute.new(
    "hs1", "hg38",
    "https://hgdownload.soe.ucsc.edu/gbdb/hs1/liftOver/hs1ToHg38.over.chain.gz",
    "https://hgdownload.soe.ucsc.edu/gbdb/hg38/liftOver/hg38ToHs1.over.chain.gz",
    chromosome_filter: ->(chromosome : String) { /\Achr(?:[1-9]|1[0-9]|2[0-2]|X|Y|M)\z/.matches?(chromosome) })

  enum PublicIntervalKind
    Regulatory
    Repeats

    def source_for(genome : String?) : PublicIntervalSource?
      case {self, genome}
      when {Regulatory, "hg38"}
        PublicIntervalSource.new("hg38", UCSC_CCRE_TABLE, :ccre)
      when {Regulatory, "hs1"}
        PublicIntervalSource.new(CHM13_FROM_GRCH38, UCSC_CCRE_TABLE, :ccre)
      when {Repeats, "hg38"}
        PublicIntervalSource.new("hg38", "rmsk", :repeat_masker)
      when {Repeats, "hs1"}
        PublicIntervalSource.new("hs1", "t2tRepeatMasker", :joined_repeat_masker)
      end
    end

    def label : String
      D4Plot.t(regulatory? ? "annotation.regulatory" : "annotation.repeats")
    end
  end

  # The assembly shown in the viewer need not be the assembly queried at UCSC.
  # Keep this distinction in the source so routing and labels cannot disagree.
  record PublicIntervalSource, coordinates : String | AssemblyProjectionRoute, table : String, format : Format do
    enum Format
      Ccre
      RepeatMasker
      JoinedRepeatMasker
    end

    def kind : PublicIntervalKind
      format.ccre? ? PublicIntervalKind::Regulatory : PublicIntervalKind::Repeats
    end

    def projection : AssemblyProjectionRoute?
      coordinates.as?(AssemblyProjectionRoute)
    end

    def genome : String
      projection.try(&.view_genome) || coordinates.as(String)
    end

    def data_genome : String
      projection.try(&.data_genome) || coordinates.as(String)
    end

    def projected? : Bool
      !projection.nil?
    end

    def title : String
      title = "#{kind.label} · #{format.ccre? ? "ENCODE cCRE" : "RepeatMasker"} (UCSC)"
      projected? ? "#{title} · #{data_genome} → #{genome}" : title
    end
  end

  record PublicInterval, chromosome : String, start1 : UInt32, end1 : UInt32,
    name : String, classification : String?, strand : String?, color : Int32, legend_class : String?

  class PublicIntervalTrack
    getter source : PublicIntervalSource, intervals : Array(PublicInterval), notice : String?

    def initialize(@source, @intervals = [] of PublicInterval, @notice = nil); end

    def self.with_notice(source : PublicIntervalSource, key : String, **args) : self
      new(source, notice: D4Plot.t(key, **args))
    end

    delegate kind, title, to: @source
  end
end
