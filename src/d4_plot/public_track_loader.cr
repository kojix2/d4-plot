require "wait_group"
require "./annotation_http"
require "./region"

module D4Plot
  class PublicTrackRequest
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

  class PublicTrackResult(T)
    getter request : PublicTrackRequest
    getter track : T

    def initialize(@request : PublicTrackRequest, @track : T); end

    def_equals_and_hash request, track
  end

  abstract class PublicTrackLoader(T)
    @mutex = Thread::Mutex.new
    @wake = Thread::ConditionVariable.new
    @pending : PublicTrackRequest?
    @result : PublicTrackResult(T)?
    @closed = false
    @generation = Atomic(Int32).new(0)
    @context : Fiber::ExecutionContext::Concurrent
    @finished = WaitGroup.new(1)
    @worker_error : Exception?

    def initialize(@get : AnnotationHTTP::Getter = ->AnnotationHTTP.get(URI, String))
      # Crystal 1.22's isolated event loop crashes while reading HTTPS sockets.
      # Use the same concurrent context as BackgroundIO for network requests.
      @context = Fiber::ExecutionContext::Concurrent.new("d4-plot-public-annotation")
      @context.spawn do
        work
      rescue ex
        @worker_error = ex
      ensure
        @finished.done
      end
    end

    def submit(source : String, genome : String, region : Region, limit : Int32) : Int32
      id = @generation.add(1) + 1
      @mutex.synchronize do
        raise D4Plot.t("errors.viewer_closed") if @closed
        @pending = PublicTrackRequest.new(id, source, genome, region, limit)
        @result = nil
        @wake.signal
      end
      id
    end

    def poll : PublicTrackResult(T)?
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
          @result = PublicTrackResult(T).new(request, track) unless @closed || request.id != @generation.get
        end
      end
    end

    protected abstract def fetch_track(request : PublicTrackRequest) : T

    private def next_request : PublicTrackRequest?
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
