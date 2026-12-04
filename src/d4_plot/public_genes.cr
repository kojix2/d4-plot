require "json"
require "uri"
require "wait_group"
require "./annotation"
require "./ucsc_annotations"

module D4Plot
  class GeneModel
    getter chromosome : String
    getter start1 : UInt32
    getter end1 : UInt32
    getter name : String
    getter strand : String?
    getter exons : Array(Tuple(UInt32, UInt32))

    def initialize(
      @chromosome : String,
      @start1 : UInt32,
      @end1 : UInt32,
      @name : String,
      @strand : String?,
      @exons : Array(Tuple(UInt32, UInt32)),
    )
    end

    def_equals_and_hash chromosome, start1, end1, name, strand, exons
  end

  class GeneTrack
    getter genes : Array(GeneModel)
    getter notice : String?

    def initialize(@genes : Array(GeneModel), @notice : String? = nil); end

    def_equals_and_hash genes, notice

    def self.notice(message : String) : self
      new([] of GeneModel, message)
    end
  end

  module PublicGenes
    GENOME_CHOICES = {
      {"hg38", "hg38/GRCh38", "knownGene"},
      {"hg19", "hg19/GRCh37", "knownGene"},
      {"hs1", "hs1/T2T-CHM13", "ncbiRefSeq"},
      {"mm39", "mm39/GRCm39", "knownGene"},
      {"mm10", "mm10/GRCm38", "knownGene"},
      {"rn7", "rn7/mRatBN7.2", "ncbiRefSeq"},
      {"danRer11", "danRer11/GRCz11", "ncbiRefSeq"},
      {"dm6", "dm6/BDGP Release 6", "ncbiRefSeq"},
      {"ce11", "ce11/WBcel235", "ncbiRefSeq"},
      {"sacCer3", "sacCer3/R64", "ncbiRefSeq"},
    }
    ENSEMBL_GENOMES = {"hg38", "hg19", "mm39"}
    SOURCES         = {"ucsc", "ensembl"}
    MAX_REGION_SIZE = 5_000_000_u32

    def self.track_for(genome : String) : String
      GENOME_CHOICES.each do |id, _, track|
        return track if id == genome
      end
      raise ArgumentError.new("Unknown public genome: #{genome}")
    end

    def self.ensembl_chromosome(name : String) : String?
      chromosome = UCSCAnnotations.chromosome(name)
      return unless chromosome
      chromosome == "chrM" ? "MT" : chromosome.lchop("chr")
    end

    def self.validate_source(source : String) : Nil
      raise ArgumentError.new("Unknown public annotation source: #{source}") unless SOURCES.includes?(source)
    end

    def self.ensembl_host(genome : String) : String
      track_for(genome)
      raise ArgumentError.new("Ensembl has no supported #{genome} interval gene endpoint") unless ensembl_supported?(genome)
      genome == "hg19" ? "https://grch37.rest.ensembl.org" : "https://rest.ensembl.org"
    end

    def self.ensembl_supported?(genome : String) : Bool
      ENSEMBL_GENOMES.includes?(genome)
    end

    def self.ensembl_path(genome : String, chromosome : String, region : Region) : String
      species = genome == "mm39" ? "mus_musculus" : "homo_sapiens"
      "/overlap/region/#{species}/#{chromosome}:#{region.start1}-#{region.end1}?feature=gene;feature=transcript;feature=exon;content-type=application/json"
    end

    def self.fetch(source : String, genome : String, chromosome : String, region : Region, limit : Int32,
                   get : AnnotationHTTP::Getter) : GeneTrack
      validate_source(source)
      if source == "ucsc"
        # Request one extra entry so exactly limit entries still fit.
        data = UCSCAnnotations.fetch(genome, track_for(genome), chromosome, region, limit + 1, get)
        parse_ucsc(data, genome, region.chromosome, limit)
      else
        uri = URI.parse(ensembl_host(genome) + ensembl_path(genome, chromosome, region))
        parse_ensembl(get.call(uri, "Ensembl"), region.chromosome, limit)
      end
    end

    def self.parse_ensembl(body : String, local_chromosome : String, limit : Int32) : GeneTrack
      root = JSON.parse(body)
      if error = root.as_h?.try(&.["error"]?)
        raise error.as_s
      end
      entries = root.as_a? || raise "Ensembl response has no features"
      transcripts = [] of Hash(String, JSON::Any)
      gene_names = {} of String => String
      exons = Hash(String, Array(Tuple(UInt32, UInt32))).new { |hash, key| hash[key] = [] of Tuple(UInt32, UInt32) }
      return GeneTrack.notice(D4Plot.t("annotation.too_many", limit: limit)) unless collect_ensembl_features(entries, limit, transcripts, gene_names, exons)
      genes = transcripts.compact_map { |fields| ensembl_gene(fields, local_chromosome, gene_names, exons) }
      return GeneTrack.notice(D4Plot.t("annotation.no_overlap")) if genes.empty?
      GeneTrack.new(genes)
    end

    private def self.collect_ensembl_features(entries : Array(JSON::Any), limit : Int32,
                                              transcripts : Array(Hash(String, JSON::Any)), gene_names : Hash(String, String),
                                              exons : Hash(String, Array(Tuple(UInt32, UInt32)))) : Bool
      entries.each do |entry|
        fields = entry.as_h? || next
        case string(fields["feature_type"]?)
        when "gene"
          if id = string(fields["id"]?)
            gene_names[id] = gene_name(fields["external_name"]?) || gene_name(fields["display_name"]?) || id
          end
        when "transcript"
          transcripts << fields
          return false if transcripts.size > limit
        when "exon"
          append_ensembl_exon(fields, exons)
        end
      end
      true
    end

    private def self.append_ensembl_exon(fields : Hash(String, JSON::Any),
                                         exons : Hash(String, Array(Tuple(UInt32, UInt32)))) : Nil
      parent = string(fields["Parent"]?)
      return unless parent
      return unless interval = ensembl_interval(fields)
      first, last = interval
      exons[parent] << {first.to_u32, last.to_u32}
    end

    private def self.ensembl_gene(fields : Hash(String, JSON::Any), local_chromosome : String,
                                  gene_names : Hash(String, String), exons : Hash(String, Array(Tuple(UInt32, UInt32)))) : GeneModel?
      return unless interval = ensembl_interval(fields)
      first, last = interval
      id = string(fields["id"]?)
      parent = string(fields["Parent"]?)
      name = (parent && gene_names[parent]?) || gene_name(fields["external_name"]?) || id || D4Plot.t("annotation.unknown_gene")
      strand = integer(fields["strand"]?)
      direction = strand == 1 ? "+" : strand == -1 ? "-" : nil
      transcript_exons = id ? exons[id]? || [] of Tuple(UInt32, UInt32) : [] of Tuple(UInt32, UInt32)
      transcript_exons = transcript_exons.select { |(start1, end1)| start1 >= first && end1 <= last }.sort_by!(&.[0])
      GeneModel.new(local_chromosome, first.to_u32, last.to_u32, name, direction, transcript_exons)
    end

    private def self.ensembl_interval(fields : Hash(String, JSON::Any)) : Tuple(Int64, Int64)?
      first = integer(fields["start"]?)
      last = integer(fields["end"]?)
      return unless first && last && first > 0 && last >= first && last <= UInt32::MAX
      {first, last}
    end

    private def self.parse_ucsc(data : UCSC::TrackData, genome : String, local_chromosome : String, limit : Int32) : GeneTrack
      return GeneTrack.notice(D4Plot.t("annotation.too_many", limit: limit)) if data.truncated? || data.entries.size > limit
      return GeneTrack.notice(D4Plot.t("annotation.no_overlap")) if data.entries.empty?
      genes = data.entries.compact_map { |entry| ucsc_gene(entry.as_h, genome, local_chromosome) }
      raise UCSC::ResponseError.new("No valid transcript coordinates in UCSC track #{track_for(genome)}") if genes.empty?
      GeneTrack.new(genes)
    end

    private def self.ucsc_gene(fields : Hash(String, JSON::Any), genome : String, local_chromosome : String) : GeneModel?
      return unless interval = ucsc_interval(fields)
      start0, end0 = interval
      name = if genome == "hs1"
               gene_name(fields["geneName2"]?) || gene_name(fields["geneName"]?)
             else
               gene_name(fields["geneName"]?) || gene_name(fields["geneName2"]?)
             end
      name ||= gene_name(fields["name2"]?) || gene_name(fields["name"]?) || D4Plot.t("annotation.unknown_gene")
      strand = string(fields["strand"]?)
      strand = nil unless strand == "+" || strand == "-"
      exons = parse_exons(fields, start0, end0)
      GeneModel.new(local_chromosome, (start0 + 1).to_u32, end0.to_u32, name, strand, exons)
    end

    private def self.ucsc_interval(fields : Hash(String, JSON::Any)) : Tuple(Int64, Int64)?
      # genePred and bigGenePred use different field names. Choose a complete
      # pair rather than mixing coordinates from the two representations.
      ucsc_interval(fields["txStart"]?, fields["txEnd"]?) ||
        ucsc_interval(fields["chromStart"]?, fields["chromEnd"]?)
    end

    private def self.ucsc_interval(start : JSON::Any?, finish : JSON::Any?) : Tuple(Int64, Int64)?
      start0 = integer(start)
      end0 = integer(finish)
      return unless start0 && end0 && start0 >= 0 && end0 > start0 && end0 <= UInt32::MAX
      {start0, end0}
    end

    private def self.parse_exons(fields : Hash(String, JSON::Any), start0 : Int64, end0 : Int64) : Array(Tuple(UInt32, UInt32))
      starts = positions(fields["exonStarts"]?)
      ends = positions(fields["exonEnds"]?)
      if starts.empty? && ends.empty?
        sizes = positions(fields["blockSizes"]?)
        offsets = positions(fields["chromStarts"]?)
        starts = offsets.map { |offset| start0 + offset }
        ends = starts.zip(sizes).map { |(start, size)| start + size }
      end
      return [] of Tuple(UInt32, UInt32) unless starts.size == ends.size
      starts.zip(ends).compact_map do |(first, last)|
        if first >= start0 && last <= end0 && last > first && last <= UInt32::MAX
          {(first + 1).to_u32, last.to_u32}
        end
      end
    end

    private def self.positions(value : JSON::Any?) : Array(Int64)
      return [] of Int64 unless value
      if array = value.as_a?
        array.compact_map { |item| integer(item) }
      elsif string = value.as_s?
        string.split(',').compact_map(&.to_i64?)
      else
        [] of Int64
      end
    end

    private def self.integer(value : JSON::Any?) : Int64?
      value.try { |item| item.as_i64? || item.as_s?.try(&.to_i64?) }
    end

    private def self.string(value : JSON::Any?) : String?
      value.try(&.as_s?)
    end

    private def self.gene_name(value : JSON::Any?) : String?
      name = string(value)
      name unless name.nil? || name.empty? || name == "none"
    end
  end

  class PublicGeneRequest
    getter id : Int32
    getter source : String
    getter genome : String
    getter region : Region
    getter limit : Int32

    def initialize(
      @id : Int32,
      @source : String,
      @genome : String,
      @region : Region,
      @limit : Int32,
    )
    end

    def_equals_and_hash id, source, genome, region, limit
  end

  class PublicGeneResult
    getter request : PublicGeneRequest
    getter track : GeneTrack

    def initialize(@request : PublicGeneRequest, @track : GeneTrack); end

    def_equals_and_hash request, track
  end

  class PublicGeneLoader
    @mutex = Thread::Mutex.new
    @wake = Thread::ConditionVariable.new
    @pending : PublicGeneRequest?
    @result : PublicGeneResult?
    @closed = false
    @generation = Atomic(Int32).new(0)
    @context : Fiber::ExecutionContext::Concurrent
    @finished = WaitGroup.new(1)
    @worker_error : Exception?

    def initialize(@get : AnnotationHTTP::Getter = ->AnnotationHTTP.get(URI, String))
      # Crystal 1.22's isolated event loop crashes while reading HTTPS sockets.
      # Use the same concurrent context as BackgroundIO for network requests.
      @context = Fiber::ExecutionContext::Concurrent.new("d4-plot-public-genes")
      @context.spawn do
        work
      rescue ex
        @worker_error = ex
      ensure
        @finished.done
      end
    end

    def submit(source : String, genome : String, region : Region, limit : Int32) : Int32
      PublicGenes.validate_source(source)
      PublicGenes.track_for(genome)
      id = @generation.add(1) + 1
      @mutex.synchronize do
        raise D4Plot.t("errors.viewer_closed") if @closed
        @pending = PublicGeneRequest.new(id, source, genome, region, limit)
        @result = nil
        @wake.signal
      end
      id
    end

    def poll : PublicGeneResult?
      @mutex.synchronize do
        result = @result
        @result = nil
        result
      end
    end

    def cancel : Nil
      @generation.add(1)
      @mutex.synchronize { @pending = @result = nil }
    end

    def close : Nil
      cancel
      @mutex.synchronize do
        @closed = true
        @wake.signal
      end
    end

    def wait : Nil
      @finished.wait
      if error = @worker_error
        raise error
      end
    end

    private def work : Nil
      while request = next_request
        next unless request.id == @generation.get
        track = fetch_track(request)
        @mutex.synchronize do
          @result = PublicGeneResult.new(request, track) unless @closed || request.id != @generation.get
        end
      end
    end

    private def fetch_track(request : PublicGeneRequest) : GeneTrack
      if request.region.length > PublicGenes::MAX_REGION_SIZE
        GeneTrack.notice(D4Plot.t("annotation.zoom_in"))
      elsif request.source == "ensembl" && !PublicGenes.ensembl_supported?(request.genome)
        GeneTrack.notice(D4Plot.t("annotation.source_unavailable", genome: request.genome, source: "Ensembl"))
      elsif chromosome = request.source == "ucsc" ? UCSCAnnotations.chromosome(request.region.chromosome, request.genome) : PublicGenes.ensembl_chromosome(request.region.chromosome)
        PublicGenes.fetch(request.source, request.genome, chromosome, request.region, request.limit, @get)
      else
        GeneTrack.notice(D4Plot.t("annotation.public_chromosome_unsupported", chromosome: request.region.chromosome.inspect))
      end
    rescue ex
      GeneTrack.notice(D4Plot.t("annotation.public_unavailable", error: ex.message || ex.class.name))
    end

    private def next_request : PublicGeneRequest?
      @mutex.synchronize do
        while @pending.nil? && !@closed
          @wake.wait(@mutex)
        end
        request = @pending
        @pending = nil
        request
      end
    end
  end
end
