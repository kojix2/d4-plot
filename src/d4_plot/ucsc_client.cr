require "json"
require "uri"

module D4Plot::UCSC
  class ResponseError < Exception; end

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
      parse_track(body, track, max_items)
    end

    private def parse_track(body : String, track : String, max_items : Int) : TrackData
      root = JSON.parse(body).as_h? || raise ResponseError.new("Invalid UCSC track response for #{track}")
      if error = root["error"]?
        raise ResponseError.new(error.as_s? || "UCSC returned an API error for #{track}") unless error.raw.nil?
      end
      entries = track_entries(root, track)
      truncated = truncation_flag(root["maxItemsLimit"]?, track)
      # Without the flag a full response cannot be distinguished from one
      # cut off at the requested limit.
      TrackData.new(entries, truncated.nil? ? entries.size >= max_items : truncated)
    rescue ex : JSON::ParseException
      raise ResponseError.new("Invalid UCSC JSON for #{track}", cause: ex)
    end

    private def track_entries(root : Hash(String, JSON::Any), track : String) : Array(JSON::Any)
      if rows = root[track]?.try(&.as_a?)
        columns = nil
        return rows.map do |row|
          if row.as_h?
            row
          elsif values = row.as_a?
            columns ||= column_names(root, track)
            raise ResponseError.new("UCSC row width does not match the schema for #{track}") unless values.size == columns.size
            JSON::Any.new(columns.zip(values).to_h)
          else
            raise ResponseError.new("Invalid UCSC data row for #{track}")
          end
        end
      end

      # An omitted array is only safe to treat as empty when the response
      # names the requested track and explicitly reports zero rows.
      count = root["itemsReturned"]?.try(&.raw)
      if root[track]?.try(&.raw).nil? && root["track"]?.try(&.as_s?) == track && (count == 0 || count == "0")
        return [] of JSON::Any
      end
      raise ResponseError.new("UCSC response has no data array for #{track}")
    end

    private def column_names(root : Hash(String, JSON::Any), track : String) : Array(String)
      # UCSC's documented jsonOutputArrays mode supplies the column order.
      schema = root["columnTypes"]?.try(&.as_h?).try(&.[track]?).try(&.as_a?)
      raise ResponseError.new("UCSC response has no column schema for #{track}") if schema.nil? || schema.empty?
      names = schema.map do |column|
        column.as_h?.try(&.["name"]?).try(&.as_s?).try(&.presence) ||
          raise ResponseError.new("Invalid UCSC column name for #{track}")
      end
      raise ResponseError.new("Duplicate UCSC column names for #{track}") unless names.uniq.size == names.size
      names
    end

    private def truncation_flag(value : JSON::Any?, track : String) : Bool?
      case value.try(&.raw)
      when nil                    then nil
      when true, 1, "true", "1"   then true
      when false, 0, "false", "0" then false
      else
        raise ResponseError.new("Invalid UCSC item limit flag for #{track}")
      end
    end
  end
end
