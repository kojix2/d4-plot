require "./annotation_renderer"
require "./plot_geometry"
require "./plot_settings"
require "./track_layer"
require "./x_axis"
require "./y_axis"

module D4Plot
  # Renders the complete scrolling plot from the same sampled views and layout
  # used by Area. Build on the UI thread so a later navigation cannot change
  # the image while BackgroundIO writes it.
  class SvgExport
    getter path : String
    @height : Int32
    @contents : String

    def self.destination(chosen_path : String) : String
      return chosen_path if chosen_path.downcase.ends_with?(".svg")
      path = "#{chosen_path}.svg"
      raise D4Plot.t("app.image_exists", name: File.basename(path)) if File.exists?(path)
      path
    end

    def initialize(@path : String, @sources : Array(String), @region : Region,
                   @layers : Array(TrackLayer), @annotation : AnnotationTrack?,
                   @settings : PlotSettings, @chromosome_size : UInt32?,
                   @width : Int32, @row_height : Float64, @shared_y : Bool,
                   @selected : Tuple(String, String)?, @public_genes : GeneTrack? = nil,
                   @public_name : String? = nil, @intervals = [] of PublicIntervalTrack)
      @stack = StackGeometry.new(@width.to_f64, @row_height, @layers.size)
      annotation_height = AnnotationRenderer.height_for(@annotation)
      annotation_height += AnnotationRenderer::MAX_HEIGHT if @public_genes
      @height = @stack.height(annotation_height + @intervals.size * AnnotationTrackLayout::COMPACT_HEIGHT)
      @contents = String.build { |io| render(io) }
    end

    def write : Nil
      destination = File.expand_path(@path)
      @sources.each do |source|
        if destination == File.expand_path(source) || same_existing_file?(destination, source)
          raise D4Plot.t("app.export_conflict")
        end
      end
      write_atomically(destination)
    end

    private def same_existing_file?(first : String, second : String) : Bool
      return false unless File.exists?(first) && File.exists?(second)
      File.same?(first, second)
    rescue File::NotFoundError
      false
    end

    # Staging beside the destination keeps rename atomic. In particular, a
    # source hard link introduced after the checks above is replaced rather
    # than truncated by an in-place write.
    private def write_atomically(destination : String) : Nil
      File.tempfile(".d4-plot-svg-", ".tmp", dir: File.dirname(destination)) do |file|
        file.print(@contents)
        file.close
        File.rename(file.path, destination)
      ensure
        file.close unless file.closed?
        File.delete?(file.path)
      end
    end

    private def render(io : IO) : Nil
      io << %(<?xml version="1.0" encoding="UTF-8"?>\n)
      io << %(<svg xmlns="http://www.w3.org/2000/svg" width="#{@width}" height="#{@height}" viewBox="0 0 #{@width} #{@height}">\n)
      io << %(<rect width="100%" height="100%" fill="white"/>\n)
      layout = @stack.plot(0)
      label(io, D4Plot.t("plot.region_header", chromosome: @region.chromosome,
        start: DisplayFormat.position(@region.start1), end: DisplayFormat.position(@region.end1),
        bases: DisplayFormat.position(@region.length)), layout.left, 8.0, layout.width, size: 13)
      draw_overview(io, layout)
      shared_range = shared_range_for
      x_ticks = XAxis.ticks(@region, layout, @stack.width, @settings.x_axis_scaled_units?) if @settings.show_axis_ticks?
      @layers.each_with_index do |layer, index|
        draw_layer(io, layer, index, shared_range, x_ticks)
      end
      label(io, D4Plot.t("plot.all_hidden"), layout.left, 110.0, layout.width, :center) if @layers.empty?
      draw_public_genes(io, layout)
      draw_intervals(io, layout)
      draw_annotation(io, layout)
      io << "</svg>\n"
    end

    private def draw_overview(io : IO, layout : PlotGeometry) : Nil
      size = @chromosome_size
      return unless size && size > 0
      y = PlotGeometry::OVERVIEW_BAR_TOP
      rect(io, layout.left, y, layout.width, PlotGeometry::OVERVIEW_BAR_HEIGHT, "#e3e8f0", radius: 5.0)
      x, width = layout.overview_viewport(@region, size)
      rect(io, x, PlotGeometry::OVERVIEW_WINDOW_TOP, width, PlotGeometry::OVERVIEW_WINDOW_HEIGHT, "#1f66ad", opacity: 0.8)
      label(io, D4Plot.t("plot.bases", number: "1"), layout.left, y + 18, 80.0)
      label(io, D4Plot.t("plot.bases", number: DisplayFormat.position(size)), layout.left + layout.width - 130, y + 18, 130.0, :right)
    end

    private def shared_range_for : Tuple(Float64, Float64)?
      return unless @shared_y
      views = @layers.compact_map(&.view).select { |view| view.region == @region }
      return if views.empty?
      @settings.y_range(views.min_of(&.minimum), views.max_of(&.maximum))
    end

    private def draw_layer(io : IO, layer : TrackLayer, index : Int32,
                           shared_range : Tuple(Float64, Float64)?, x_ticks : Array(XAxis::Tick)?) : Nil
      layout = @stack.plot(index)
      top = @stack.row_top(index)
      if layer.source.key == @selected
        rect(io, 0.0, top, @stack.width, 27.0, "#f0f5f7")
        rect(io, 2.0, top, 3.0, 27.0, "#296b94")
      end
      max_chars = Math.max((layout.width / 8).to_i, 12)
      title = "#{index + 1}. #{layer.source.label}"
      title = title[0, max_chars - 1] + "…" if title.size > max_chars
      label(io, title, layout.left, top + 5, layout.width, size: 12)

      if (view = layer.view) && view.region == @region
        draw_signal_row(io, view, layout, shared_range)
      else
        label(io, layer.error || D4Plot.t("plot.waiting"), layout.left, layout.top + 20, layout.width, :center)
      end
      draw_ticks(io, layout, x_ticks) if x_ticks
    end

    private def draw_signal_row(io : IO, view : SampledView, layout : PlotGeometry,
                                shared_range : Tuple(Float64, Float64)?) : Nil
      range = shared_range || @settings.y_range(view.minimum, view.maximum)
      draw_grid(io, layout, range)
      clip_id = "plot-#{layout.top.to_i}"
      clip(io, clip_id, layout.left, layout.top, layout.width, layout.height)
      io << %(<g clip-path="url(##{clip_id})">\n)
      red, green, blue, alpha = @settings.plot_color
      color = rgb(red, green, blue)
      io << %(<path d="#{signal_path(view, layout, range, true)}" fill="#{color}" fill-opacity="#{num(alpha * 0.25)}"/>\n)
      io << %(<path d="#{signal_path(view, layout, range, false)}" fill="none" stroke="#{color}" stroke-opacity="#{num(alpha)}" stroke-width="1.5"/>\n)
      @settings.h_lines.each do |value|
        next unless range[0] <= value <= range[1]
        line(io, layout.left, y_for(value, layout, range), layout.left + layout.width,
          y_for(value, layout, range), "#bf4d1f")
      end
      io << "</g>\n"
      @settings.h_lines.each do |value|
        next unless range[0] <= value <= range[1]
        label(io, DisplayFormat.value(value), layout.left + layout.width - 80,
          y_for(value, layout, range) - 18, 75.0, :right)
      end
      scale = @settings.y_min ? D4Plot.t("plot.fixed_y") : @shared_y ? D4Plot.t("app.shared_y") : D4Plot.t("plot.auto_y")
      label(io, view.summary(D4Plot.t("plot.mean"), scale), layout.left, layout.top + layout.height + 30, layout.width, :right)
    end

    private def signal_path(view : SampledView, layout : PlotGeometry,
                            range : Tuple(Float64, Float64), filled : Bool) : String
      String.build do |path|
        start_x = layout.x_for(view.region.start0.to_i64, @region)
        start_y = filled ? y_for(0.0.clamp(range[0], range[1]), layout, range) : y_for(view.points.first[1], layout, range)
        path << "M" << num(start_x) << " " << num(start_y)
        view.points.each_with_index do |point, index|
          left, right = view.bin_edges(index)
          y = y_for(point[1], layout, range)
          path << " L" << num(layout.x_for(left, @region)) << " " << num(y)
          path << " L" << num(layout.x_for(right, @region)) << " " << num(y)
        end
        if filled
          path << " L" << num(layout.x_for(view.region.end0_exclusive.to_i64, @region)) << " " << num(start_y) << " Z"
        end
      end
    end

    private def draw_grid(io : IO, layout : PlotGeometry, range : Tuple(Float64, Float64)) : Nil
      ticks = YAxis.ticks(range, layout.height)
      width = layout.left - 12
      size = YAxis.label_size(ticks, width)
      ticks.each do |tick|
        y = y_for(tick.value, layout, range)
        line(io, layout.left, y, layout.left + layout.width, y, "#e0e5eb")
        label(io, tick.label, 2.0, y - 8 * size / 11, width, :right, size)
      end
    end

    private def draw_ticks(io : IO, layout : PlotGeometry, ticks : Array(XAxis::Tick)) : Nil
      y = layout.top + layout.height
      ticks.each do |tick|
        line(io, tick.x, y, tick.x, y + 4.0, "#858f99")
        label(io, tick.label, tick.label_left, y + 8, tick.label_width, :center)
      end
    end

    private def draw_intervals(io : IO, plot : PlotGeometry) : Nil
      top = @stack.annotation_top
      top += AnnotationRenderer::MAX_HEIGHT if @public_genes
      @intervals.each do |track|
        layout = AnnotationTrackLayout.new(track, @region, plot.left, top, plot.width)
        line(io, plot.left, top, plot.left + plot.width, top, "#c7ccd1")
        # SVG uses the reader's sans-serif font. Allow extra space for wide glyphs.
        measure = ->(text : String) { text.each_char.sum(0.0) { |char| char.ascii? ? 7.0 : 12.0 } }
        id = "header-#{track.kind.to_s.downcase}"
        clip(io, id, plot.left, top, plot.width, AnnotationRenderer::HEADER_HEIGHT)
        io << %(<g clip-path="url(##{id})">)
        title = track.kind.title
        label(io, title, plot.left, top + 1, plot.width)
        layout.each_legend_label(measure.call(title), measure) do |x, text, color|
          if color
            rect(io, x, top + 5, 8, 8, "#%06x" % color)
            x += 12
          end
          label(io, text, x, top + 1, plot.width)
        end
        io << "</g>\n"
        if notice = track.notice
          label(io, notice, plot.left, top + 21, plot.width, :center, color: "#73787f")
        else
          layout.items.each do |item|
            feature = item.feature.as(PublicInterval)
            rect(io, item.left, item.y - 4, Math.max(item.right - item.left, 1.0), 8, "#%06x" % feature.color)
          end
        end
        top += layout.height
      end
    end

    private def draw_annotation(io : IO, layout : PlotGeometry) : Nil
      track = @annotation
      return unless track
      top = @stack.annotation_top
      top += AnnotationRenderer::MAX_HEIGHT if @public_genes
      top += @intervals.size * AnnotationTrackLayout::COMPACT_HEIGHT
      line(io, layout.left, top, layout.left + layout.width, top, "#c7ccd1")
      label(io, D4Plot.t("annotation.local_title"), layout.left, top + 4, layout.width)
      if notice = track.notice
        label(io, notice, layout.left, top + AnnotationRenderer::HEADER_HEIGHT + 12, layout.width, :center, color: "#73787f")
        return
      end

      clip(io, "annotations", layout.left, top, layout.width, AnnotationRenderer::MAX_HEIGHT)
      io << %(<g clip-path="url(#annotations)">\n)
      lanes = AnnotationLaneAllocator.new(((AnnotationRenderer::MAX_HEIGHT - AnnotationRenderer::HEADER_HEIGHT) / AnnotationRenderer::LANE).floor.to_i - 1)
      hidden = 0
      track.features.sort_by { |feature| {feature.start1, feature.end1, feature.kind} }.each do |feature|
        if lane = lanes.assign(feature)
          draw_feature(io, feature, lane, layout, top + AnnotationRenderer::HEADER_HEIGHT)
        else
          hidden += 1
        end
      end
      io << "</g>\n"
      if hidden > 0
        label(io, D4Plot.t("plot.additional_features", number: hidden), layout.left,
          top + AnnotationRenderer::MAX_HEIGHT - 17, layout.width, :center, color: "#73787f")
      end
    end

    private def draw_public_genes(io : IO, layout : PlotGeometry) : Nil
      track = @public_genes
      return unless track
      top = @stack.annotation_top
      line(io, layout.left, top, layout.left + layout.width, top, "#c7ccd1")
      label(io, @public_name || D4Plot.t("annotation.public_title", genome: "", source: "UCSC"), layout.left, top + 4, layout.width)
      if notice = track.notice
        label(io, notice, layout.left, top + AnnotationRenderer::HEADER_HEIGHT + 12, layout.width, :center, color: "#73787f")
        return
      end
      clip(io, "public-genes", layout.left, top, layout.width, AnnotationRenderer::MAX_HEIGHT)
      io << %(<g clip-path="url(#public-genes)">\n)
      lanes = AnnotationLaneAllocator.new(((AnnotationRenderer::MAX_HEIGHT - AnnotationRenderer::HEADER_HEIGHT) / AnnotationRenderer::LANE).floor.to_i - 1)
      hidden = 0
      track.genes.sort_by { |gene| {gene.start1, gene.end1} }.each do |gene|
        if lane = lanes.assign(gene.start1, gene.end1)
          draw_gene(io, gene, lane, layout, top + AnnotationRenderer::HEADER_HEIGHT)
        else
          hidden += 1
        end
      end
      io << "</g>\n"
      if hidden > 0
        label(io, D4Plot.t("plot.additional_features", number: hidden), layout.left,
          top + AnnotationRenderer::MAX_HEIGHT - 17, layout.width, :center, color: "#73787f")
      end
    end

    private def draw_gene(io : IO, gene : GeneModel, lane : Int32, layout : PlotGeometry, top : Float64) : Nil
      x1 = layout.x_for(gene.start1.to_i64 - 1, @region).clamp(layout.left, layout.left + layout.width)
      x2 = layout.x_for(gene.end1.to_i64, @region).clamp(layout.left, layout.left + layout.width)
      y = top + 18.0 + lane * AnnotationRenderer::LANE
      line(io, x1, y, x2, y, "#2e4757")
      if (strand = gene.strand) && (strand == "+" || strand == "-") && x2 - x1 > 12
        direction = strand == "+" ? 1.0 : -1.0
        tip = strand == "+" ? x2 - 2 : x1 + 2
        io << %(<path d="M#{num(tip - 4 * direction)} #{num(y - 3)} L#{num(tip)} #{num(y)} L#{num(tip - 4 * direction)} #{num(y + 3)}" fill="none" stroke="#2e4757"/>\n)
      end
      if x2 - x1 > 34
        characters = Math.max(((x2 - x1) / 8).floor.to_i, 2)
        name = gene.name
        name = name[0, characters - 1] + "…" if name.size > characters
        label(io, name, x1 + 3, y - 18, x2 - x1 - 6, color: "#262626")
      end
      gene.exons.each do |(first, last)|
        left = layout.x_for(first.to_i64 - 1, @region).clamp(layout.left, layout.left + layout.width)
        right = layout.x_for(last.to_i64, @region).clamp(layout.left, layout.left + layout.width)
        rect(io, left, y - 4, Math.max(right - left, 1.0), 8, "#1f5c85", opacity: 0.9) if right > left
      end
    end

    private def draw_feature(io : IO, feature : AnnotationFeature, lane : Int32,
                             layout : PlotGeometry, top : Float64) : Nil
      x1 = layout.x_for(feature.start1.to_i64 - 1, @region).clamp(layout.left, layout.left + layout.width)
      x2 = layout.x_for(feature.end1.to_i64, @region).clamp(layout.left, layout.left + layout.width)
      width = {x2 - x1, 1.0}.max
      y = top + 18.0 + lane * AnnotationRenderer::LANE
      if feature.kind == "exon"
        rect(io, x1, y - 4, width, 8.0, "#1f5c85", opacity: 0.9)
      else
        line(io, x1, y, x2, y, "#2e4757")
        if strand = feature.strand
          if (strand == "+" || strand == "-") && x2 - x1 > 12
            direction = strand == "+" ? 1.0 : -1.0
            tip = strand == "+" ? x2 - 2 : x1 + 2
            io << %(<path d="M#{num(tip - 4 * direction)} #{num(y - 3)} L#{num(tip)} #{num(y)} L#{num(tip - 4 * direction)} #{num(y + 3)}" fill="none" stroke="#2e4757"/>\n)
          end
        end
        if width > 34
          name = feature.name || feature.kind
          characters = Math.max((width / 8).floor.to_i, 2)
          name = name[0, characters - 1] + "…" if name.size > characters
          label(io, name, x1 + 3, y - 18, width - 6, color: "#262626")
        end
      end
    end

    private def y_for(value : Float64, layout : PlotGeometry, range : Tuple(Float64, Float64)) : Float64
      layout.top + layout.height * (1.0 - PlotSettings.normalized_position(value, range[0], range[1]))
    end

    private def rect(io : IO, x : Number, y : Number, width : Number, height : Number,
                     fill : String, opacity : Float64 = 1.0, radius : Float64 = 0.0) : Nil
      io << %(<rect x="#{num(x)}" y="#{num(y)}" width="#{num(width)}" height="#{num(height)}" fill="#{fill}" fill-opacity="#{num(opacity)}" rx="#{num(radius)}"/>\n)
    end

    private def line(io : IO, x1 : Number, y1 : Number, x2 : Number, y2 : Number, color : String) : Nil
      io << %(<line x1="#{num(x1)}" y1="#{num(y1)}" x2="#{num(x2)}" y2="#{num(y2)}" stroke="#{color}"/>\n)
    end

    private def clip(io : IO, id : String, x : Number, y : Number, width : Number, height : Number) : Nil
      io << %(<defs><clipPath id="#{id}"><rect x="#{num(x)}" y="#{num(y)}" width="#{num(width)}" height="#{num(height)}"/></clipPath></defs>\n)
    end

    private def label(io : IO, value : String, x : Number, y : Number, width : Number,
                      align : Symbol = :left, size : Number = 11, color : String = "#2e3947") : Nil
      text_x = case align
               when :center then x.to_f + width / 2
               when :right  then x.to_f + width
               else              x.to_f
               end
      anchor = align == :center ? "middle" : align == :right ? "end" : "start"
      io << %(<text x="#{num(text_x)}" y="#{num(y.to_f + size)}" fill="#{color}" font-family="sans-serif" font-size="#{size}" text-anchor="#{anchor}">)
      xml_text(io, value)
      io << "</text>\n"
    end

    private def xml_text(io : IO, value : String) : Nil
      value.each_char do |char|
        case char
        when '&'  then io << "&amp;"
        when '<'  then io << "&lt;"
        when '>'  then io << "&gt;"
        when '"'  then io << "&quot;"
        when '\'' then io << "&apos;"
        else
          codepoint = char.ord
          io << (codepoint < 32 && char != '\t' && char != '\n' && char != '\r' ? '�' : char)
        end
      end
    end

    private def rgb(red : Float64, green : Float64, blue : Float64) : String
      "rgb(#{(red * 255).round.to_i},#{(green * 255).round.to_i},#{(blue * 255).round.to_i})"
    end

    private def num(value : Number) : String
      "%.3f" % value.to_f
    end
  end
end
