require "compress/gzip"
require "digest/sha256"
require "path"
require "./annotation_http"
require "./assembly_chain"
require "./assembly_projection_route"

module D4Plot
  # One pair of direction-specific chain indexes, reused across viewports.
  # Only the chains are cached here, not the underlying annotations.
  class AssemblyProjection
    private MERGE_GAP       =     2_000_u32
    private MAX_WINDOWS     =             8
    private MAX_QUERY_BASES = 5_000_000_i64

    getter route : AssemblyProjectionRoute
    @view_to_data : AssemblyChain?
    @data_to_view : AssemblyChain?

    def initialize(@route : AssemblyProjectionRoute, cache_directory : String? = nil)
      @store = ChainStore.new(cache_directory, @route.chromosome_filter)
    end

    enum Unavailable
      Unaligned
      TooFragmented
    end

    class View
      getter windows : Array(GenomicSpan)

      def initialize(@span : GenomicSpan, @windows : Array(GenomicSpan), @reverse : AssemblyChain,
                     @forward : Proc(AssemblyChain), @cancellation : AnnotationHTTP::Cancellation)
      end

      def project(feature : GenomicSpan) : AssemblyChain::Mapping?
        @cancellation.check!
        return unless mapping = @forward.call.unique_mapping(feature)
        return unless mapping.span.overlaps?(@span)

        # The two directions can disagree around duplicated or rearranged
        # sequence. Require a unique placement that maps back to the feature.
        mapping if @reverse.unique_mapping(mapping.span) == AssemblyChain::Mapping.new(feature, mapping.reverse)
      end
    end

    def self.default_cache_directory : String
      {% if flag?(:win32) %}
        File.join(absolute_directory("LOCALAPPDATA") || Path.home.to_s, "D4 Plot", "Cache", "chains")
      {% elsif flag?(:darwin) %}
        File.join(Path.home, "Library", "Caches", "D4 Plot", "chains")
      {% else %}
        File.join(absolute_directory("XDG_CACHE_HOME") || File.join(Path.home, ".cache"), "d4-plot", "chains")
      {% end %}
    end

    private def self.absolute_directory(name : String) : String?
      if value = ENV[name]?
        value if Path.new(value).absolute?
      end
    end

    def prepare(span : GenomicSpan, get : AnnotationHTTP::Getter, cancellation : AnnotationHTTP::Cancellation) : View | Unavailable
      reverse = @view_to_data ||= @store.load(@route.view_to_data_url, get, cancellation)
      windows = query_windows(reverse, span, cancellation)
      return Unavailable::TooFragmented unless windows
      return Unavailable::Unaligned if windows.empty?

      # Do not load the forward chain until a returned feature needs it.
      forward = -> { @data_to_view ||= @store.load(@route.data_to_view_url, get, cancellation) }
      View.new(span, windows, reverse, forward, cancellation)
    end

    private def query_windows(chain : AssemblyChain, view : GenomicSpan, cancellation : AnnotationHTTP::Cancellation) : Array(GenomicSpan)?
      spans = [] of GenomicSpan
      chain.each_projection(view) { |mapping| spans << mapping.span }
      cancellation.check!
      spans.sort_by! { |span| {span.chromosome, span.start0} }
      merged = [] of GenomicSpan
      spans.each do |span|
        if (previous = merged.last?) && previous.chromosome == span.chromosome && span.start0.to_i64 <= previous.end0.to_i64 + MERGE_GAP
          merged[-1] = GenomicSpan.new(previous.chromosome, previous.start0, Math.max(previous.end0, span.end0))
        else
          return if merged.size >= MAX_WINDOWS
          merged << span
        end
      end
      merged if merged.sum(0_i64, &.length) <= MAX_QUERY_BASES
    end

    private class ChainStore
      private MAX_CHAIN_BYTES = 8 * 1024 * 1024

      def initialize(@directory : String?, @chromosome_filter : Proc(String, Bool)?); end

      def load(url : String, get : AnnotationHTTP::Getter, cancellation : AnnotationHTTP::Cancellation) : AssemblyChain
        cancellation.check!
        check_cancelled = ->cancellation.check!
        # Different assembly hubs can use the same filename. Key the raw
        # compressed file by its URL, independently of the chromosome filter.
        path = @directory.try { |dir| File.join(dir, "#{Digest::SHA256.hexdigest(url)}.chain.gz") }
        if path && (cached = read_cached(path, check_cancelled))
          return cached
        end

        uri = URI.parse(url)
        compressed = get.call(uri, uri.host || "LiftOver")
        raise ArgumentError.new("UCSC assembly chain is too large") if compressed.bytesize > MAX_CHAIN_BYTES
        chain = Compress::Gzip::Reader.open(IO::Memory.new(compressed.to_slice)) do |input|
          AssemblyChain.read(input, check_cancelled, chromosome_filter: @chromosome_filter)
        end
        save_cached(path, compressed) if path
        chain
      end

      private def read_cached(path : String, check_cancelled : Proc(Nil)) : AssemblyChain?
        info = File.info?(path)
        return unless info && info.file? && info.size <= MAX_CHAIN_BYTES
        # Close the file even if a corrupt gzip header raises before the reader
        # is constructed. Windows cannot replace the cache with an open handle.
        File.open(path) do |file|
          Compress::Gzip::Reader.open(file) do |input|
            AssemblyChain.read(input, check_cancelled, chromosome_filter: @chromosome_filter)
          end
        end
      rescue File::Error | IO::Error | Compress::Gzip::Error | Compress::Deflate::Error | ArgumentError
        # Replace an incomplete or corrupt cache entry, but propagate cancellation.
        nil
      end

      private def save_cached(path : String, compressed : String) : Nil
        dir = File.dirname(path)
        Dir.mkdir_p(dir)
        File.tempfile(".chain-", ".gz", dir: dir) do |file|
          file.write(compressed.to_slice)
          file.close
          File.rename(file.path, path)
        ensure
          File.delete(file.path) if File.exists?(file.path)
        end
      rescue File::Error | IO::Error
        # Annotation still works if a machine has no writable cache directory.
        nil
      end
    end
  end
end
