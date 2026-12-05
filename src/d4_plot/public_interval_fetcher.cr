require "./assembly_projection"
require "./public_genes"
require "./public_track_loader"
require "./ucsc_interval_rows"

module D4Plot
  # A fetcher belongs to one worker and reuses its chain indexes across views.
  class PublicIntervalFetcher
    @projection : AssemblyProjection?

    def initialize(@cache_directory : String? = nil); end

    def fetch(source : PublicIntervalSource, region : Region, limit : Int32, get : AnnotationHTTP::Getter,
              cancellation : AnnotationHTTP::Cancellation = AnnotationHTTP::Cancellation.new) : PublicIntervalTrack
      cancellation.check!
      if region.length > PublicGenes::MAX_REGION_SIZE
        return PublicIntervalTrack.with_notice(source, "annotation.interval_zoom")
      end
      unless chromosome = UCSCAnnotations.chromosome(region.chromosome, source.genome)
        return PublicIntervalTrack.with_notice(source, "annotation.public_chromosome_unsupported", chromosome: region.chromosome.inspect)
      end

      view = GenomicSpan.new(chromosome, region.start0, region.end0_exclusive)
      if route = source.projection
        placement = projection_for(route).prepare(view, get, cancellation)
        fetch_projected(source, placement, region.chromosome, limit, get, cancellation)
      else
        fetch_native(source, view, region.chromosome, limit, get)
      end
    end

    private def fetch_native(source, view, display_chromosome, limit, get) : PublicIntervalTrack
      data = query(source, view, limit + 1, get)
      return too_many(source, limit) if data.truncated? || data.entries.size > limit
      return no_overlap(source) if data.entries.empty?

      intervals = [] of PublicInterval
      decoded = false
      UCSCIntervalRows.each(source, view.chromosome, data.entries) do |feature|
        decoded = true
        # A bigRmsk row can overlap a query through unaligned ends or gaps.
        next if source.format.joined_repeat_masker? && !feature.span.overlaps?(view)
        intervals << feature.display(display_chromosome)
        return too_many(source, limit) if intervals.size > limit
      end
      raise UCSC::ResponseError.new("No valid intervals in UCSC track #{source.table}") unless decoded
      intervals.empty? ? no_overlap(source) : PublicIntervalTrack.new(source, intervals)
    end

    private def projection_for(route : AssemblyProjectionRoute) : AssemblyProjection
      if (projection = @projection) && projection.route == route
        return projection
      end
      @projection = AssemblyProjection.new(route, @cache_directory)
    end

    private def fetch_projected(source, placement, display_chromosome, limit, get, cancellation) : PublicIntervalTrack
      case placement
      in AssemblyProjection::View
        collect_projected(source, placement, display_chromosome, limit, get, cancellation)
      in AssemblyProjection::Unavailable
        case placement
        in .unaligned?
          PublicIntervalTrack.with_notice(source, "annotation.no_source_alignment", genome: source.data_genome)
        in .too_fragmented?
          PublicIntervalTrack.with_notice(source, "annotation.interval_zoom")
        end
      end
    end

    private def collect_projected(source, placement, display_chromosome, limit, get, cancellation) : PublicIntervalTrack
      intervals = Set(PublicInterval).new
      # Merged windows can contain source cCREs that do not project into the
      # view. Allow some headroom but never display a truncated subset.
      request_limit = 2 * limit + 1
      placement.windows.each do |window|
        cancellation.check!
        data = query(source, window, request_limit, get)
        return too_many(source, limit) if data.truncated?
        UCSCIntervalRows.each(source, window.chromosome, data.entries) do |feature|
          next unless feature.span.overlaps?(window)
          next unless mapping = placement.project(feature.span)
          intervals << feature.display(display_chromosome, mapping.span, reverse: mapping.reverse)
          return too_many(source, limit) if intervals.size > limit
        end
      end
      return no_overlap(source) if intervals.empty?
      PublicIntervalTrack.new(source, intervals.to_a.sort_by! { |item| {item.start1, item.end1, item.name} })
    end

    private def query(source, window, limit, get) : UCSC::TrackData
      region = Region.new(window.chromosome, window.start0 + 1, window.end0)
      UCSCAnnotations.fetch(source.data_genome, source.table, window.chromosome, region, limit, get)
    end

    private def no_overlap(source) : PublicIntervalTrack
      PublicIntervalTrack.with_notice(source, "annotation.no_overlap")
    end

    private def too_many(source, limit) : PublicIntervalTrack
      PublicIntervalTrack.with_notice(source, "annotation.too_many", limit: limit)
    end
  end

  class PublicIntervalLoader < PublicTrackLoader(PublicIntervalTrack)
    @fetcher : PublicIntervalFetcher?

    def initialize(@kind : PublicIntervalKind, get : AnnotationHTTP::RequestGetter = ->AnnotationHTTP.get(URI, String, AnnotationHTTP::Cancellation))
      super(get)
    end

    protected def fetch_track(request : PublicTrackRequest, get : AnnotationHTTP::Getter) : PublicIntervalTrack
      source = @kind.source_for(request.genome) || raise ArgumentError.new("No UCSC #{@kind} source for #{request.genome}")
      fetch(source, request, get)
    end

    private def fetch(source, request, get) : PublicIntervalTrack
      fetcher = @fetcher ||= PublicIntervalFetcher.new(AssemblyProjection.default_cache_directory)
      fetcher.fetch(source, request.region, request.limit, get, request.cancellation)
    rescue ex : AnnotationHTTP::Cancelled
      raise ex
    rescue ex
      PublicIntervalTrack.new(source, notice: "#{D4Plot.t("annotation.unavailable")} · #{ex.message || ex.class.name}")
    end
  end
end
