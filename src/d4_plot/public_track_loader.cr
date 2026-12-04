require "wait_group"
require "./annotation_http"
require "./region"

module D4Plot
  class PublicTrackRequest
    getter cancellation = AnnotationHTTP::Cancellation.new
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
    @active : PublicTrackRequest?
    @result : PublicTrackResult(T)?
    @closed = false
    @next_id = 0
    @context : Fiber::ExecutionContext::Concurrent
    @finished = WaitGroup.new(1)
    @worker_error : Exception?

    def initialize(@get : AnnotationHTTP::RequestGetter = ->AnnotationHTTP.get(URI, String, AnnotationHTTP::Cancellation))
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
      @mutex.synchronize do
        raise D4Plot.t("errors.viewer_closed") if @closed
        discard_requests
        @next_id += 1
        @pending = PublicTrackRequest.new(@next_id, source, genome, region, limit)
        @wake.signal
        @next_id
      end
    end

    def poll : PublicTrackResult(T)?
      @mutex.synchronize do
        result = @result
        @result = nil
        result
      end
    end

    def cancel : Nil
      @mutex.synchronize { discard_requests }
    end

    def close : Nil
      @mutex.synchronize do
        @closed = true
        discard_requests
        @wake.signal
      end
    end

    # Called under @mutex so selecting a request and cancelling it are ordered.
    private def discard_requests : Nil
      @active.try(&.cancellation.cancel)
      @pending = @result = nil
    end

    def wait : Nil
      @finished.wait
      if error = @worker_error
        raise error
      end
    end

    private def work : Nil
      while request = next_request
        track = load(request)
        @mutex.synchronize do
          @active = nil
          if track && !request.cancellation.cancelled?
            @result = PublicTrackResult(T).new(request, track)
          end
        end
      end
    end

    private def load(request : PublicTrackRequest) : T?
      request.cancellation.check!
      get = ->(uri : URI, source : String) { @get.call(uri, source, request.cancellation) }
      fetch_track(request, get)
    rescue AnnotationHTTP::Cancelled
      nil
    end

    protected abstract def fetch_track(request : PublicTrackRequest, get : AnnotationHTTP::Getter) : T

    private def next_request : PublicTrackRequest?
      @mutex.synchronize do
        while @pending.nil? && !@closed
          @wake.wait(@mutex)
        end
        @active = @pending
        @pending = nil
        @active
      end
    end
  end
end
