require "./annotation_http"
require "./region"
require "./ucsc_client"

module D4Plot
  # Adapts D4 Plot's regions and HTTP policy to the UCSC client. Individual
  # annotations choose the track and interpret its fields.
  module UCSCAnnotations
    def self.fetch(genome : String, track : String, chromosome : String, region : Region, max_items : Int,
                   get : AnnotationHTTP::Getter = ->AnnotationHTTP.get(URI, String)) : UCSC::TrackData
      client = UCSC::Client.new(->(uri : URI) { get.call(uri, "UCSC") })
      client.fetch_track(genome, track, chromosome, region.start0, region.end0_exclusive, max_items)
    end

    # The D4 header does not identify an assembly. Map only conventional
    # chromosome names so arbitrary contigs are not silently rewritten.
    def self.chromosome(name : String, genome : String = "hg38") : String?
      return name if /\Achr(?:[1-9][0-9]*|X|Y|M)\z/.matches?(name)
      return "chr#{name}" if /\A(?:[1-9][0-9]*|X|Y)\z/.matches?(name)
      return "chrM" if {"M", "MT", "chrMT"}.includes?(name)
      if genome == "dm6"
        return name if /\Achr(?:2L|2R|3L|3R|4)\z/.matches?(name)
        return "chr#{name}" if /\A(?:2L|2R|3L|3R|4)\z/.matches?(name)
      elsif {"ce11", "sacCer3"}.includes?(genome)
        roman = genome == "ce11" ? "(?:I|II|III|IV|V)" : "(?:I|II|III|IV|V|VI|VII|VIII|IX|X|XI|XII|XIII|XIV|XV|XVI)"
        return name if /\Achr#{roman}\z/.matches?(name)
        return "chr#{name}" if /\A#{roman}\z/.matches?(name)
      end
      nil
    end
  end
end
