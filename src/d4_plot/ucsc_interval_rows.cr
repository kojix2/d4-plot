require "json"
require "./genomic_span"
require "./public_intervals"

module D4Plot
  # Decode UCSC rows in source coordinates. Convert to the viewer's inclusive
  # coordinates only when a native or projected placement is ready to display.
  module UCSCIntervalRows
    alias Fields = Hash(String, JSON::Any)

    record Feature, span : GenomicSpan, name : String, classification : String?,
      strand : String?, color : Int32, legend_class : String? do
      def display(chromosome : String, placement : GenomicSpan = span, *, reverse = false) : PublicInterval
        PublicInterval.new(chromosome, placement.start0 + 1, placement.end0, name,
          classification, reverse ? reversed_strand : strand, color, legend_class)
      end

      private def reversed_strand : String?
        case strand
        when "+" then "-"
        when "-" then "+"
        else          strand
        end
      end
    end

    def self.each(source : PublicIntervalSource, chromosome : String, rows : Array(JSON::Any), & : Feature ->) : Nil
      rows.each do |row|
        fields = row.as_h
        case source.format
        when .ccre?
          if feature = ccre(fields, chromosome, source.table)
            yield feature
          end
        when .repeat_masker?
          if feature = repeat_masker(fields, chromosome, source.table)
            yield feature
          end
        when .joined_repeat_masker?
          joined_repeat(fields, chromosome, source.table) { |feature| yield feature }
        end
      end
    end

    private def self.ccre(fields : Fields, chromosome : String, fallback_name : String) : Feature?
      return if (name = text(fields, "chrom")) && name != chromosome
      return unless span = bounds(fields, chromosome, "chromStart", "chromEnd")
      classification = text(fields, "cCRE_class")
      Feature.new(span, text(fields, "name") || fallback_name, classification, text(fields, "strand"), ccre_color(fields), classification)
    end

    private def self.ccre_color(fields : Fields) : Int32
      # UCSC exposes bigBed itemRgb under its historical "reserved" name.
      rgb = text(fields, "reserved").try(&.split(',').map(&.to_u8?))
      return 0x64748b unless rgb && rgb.size == 3 && (red = rgb[0]) && (green = rgb[1]) && (blue = rgb[2])
      (red.to_i << 16) | (green.to_i << 8) | blue.to_i
    end

    private def self.repeat_masker(fields : Fields, chromosome : String, fallback_name : String) : Feature?
      return unless span = bounds(fields, chromosome, "genoStart", "genoEnd")
      repeat(span, text(fields, "repName") || fallback_name, text(fields, "repClass"), text(fields, "repFamily"), text(fields, "strand"))
    end

    private def self.joined_repeat(fields : Fields, chromosome : String, fallback_name : String, & : Feature ->) : Nil
      return unless span = bounds(fields, chromosome, "chromStart", "chromEnd")
      starts = text(fields, "blockStarts").try(&.rchop(",").split(','))
      sizes = text(fields, "blockSizes").try(&.rchop(",").split(','))
      return unless starts && sizes && starts.size == sizes.size == integer(fields, "blockCount")

      label = text(fields, "name") || fallback_name
      name, _, classes = label.partition('#')
      group, _, family = classes.partition('/')
      strand = text(fields, "strand")
      starts.each_with_index do |start, index|
        offset = start.to_i64?
        length = sizes[index].to_i64?
        # A start of -1 signals an unaligned segment of the repeat model.
        next unless offset && length && 0 <= offset < span.length && 0 < length <= span.length - offset
        first = span.start0 + offset.to_u32
        fragment = GenomicSpan.new(chromosome, first, first + length.to_u32)
        yield repeat(fragment, name, group.presence, family.presence, strand)
      end
    end

    private def self.repeat(span, name, group, family, strand) : Feature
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
      Feature.new(span, name, classification, strand, color, group)
    end

    private def self.bounds(fields, chromosome, start_key, end_key) : GenomicSpan?
      first = integer(fields, start_key)
      last = integer(fields, end_key)
      if first && last && 0 <= first < last <= UInt32::MAX
        GenomicSpan.new(chromosome, first.to_u32, last.to_u32)
      end
    end

    private def self.integer(fields : Fields, key : String) : Int64?
      fields[key]?.try(&.raw.to_s.to_i64?)
    end

    private def self.text(fields : Fields, key : String) : String?
      fields[key]?.try(&.as_s?)
    end
  end
end
