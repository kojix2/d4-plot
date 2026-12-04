require "json"
require "uri"

module D4Plot::UCSC
  class TrackData
    getter entries : Array(JSON::Any)
    getter? truncated : Bool

    def initialize(@entries : Array(JSON::Any), @truncated : Bool = false); end
  end

  # UCSC wire format only. Track-specific fields and coordinate conversion
  # belong to the caller, as do transport settings such as proxies.
  class Client
    private ORIGIN = "https://api.genome.ucsc.edu"

    def initialize(@get : Proc(URI, String)); end

    def fetch_track(genome : String, track : String, chromosome : String,
                    start0 : Int, end0_exclusive : Int, max_items : Int) : TrackData
      raise ArgumentError.new("Invalid UCSC interval") unless start0 >= 0 && end0_exclusive > start0
      raise ArgumentError.new("UCSC item limit must be positive") unless max_items > 0

      params = URI::Params.encode({
        "genome"         => genome,
        "track"          => track,
        "chrom"          => chromosome,
        "start"          => start0.to_s,
        "end"            => end0_exclusive.to_s,
        "maxItemsOutput" => max_items.to_s,
      })
      body = @get.call(URI.parse("#{ORIGIN}/getData/track?#{params}"))
      root = JSON.parse(body).as_h? || raise "Invalid UCSC track response"
      if error = root["error"]?
        raise(error.as_s? || "UCSC returned an API error")
      end
      entries = root[track]?.try(&.as_a?) || raise "UCSC response has no data array for #{track}"
      TrackData.new(entries, root["maxItemsLimit"]?.try(&.as_bool?) == true)
    end
  end
end
