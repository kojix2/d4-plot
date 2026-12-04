require "uing"
require "./i18n"
require "./annotation_layout"

module D4Plot
  class AnnotationRenderer
    LANE          = AnnotationTrackLayout::LANE
    MAX_HEIGHT    = AnnotationTrackLayout::HEIGHT
    HEADER_HEIGHT = AnnotationTrackLayout::HEADER_HEIGHT

    def self.height_for(track : AnnotationTrack?)
      # Keep the annotation lane stable when panning through empty or dense areas.
      track.nil? ? 0.0 : MAX_HEIGHT
    end

    def draw(ctx, layout : AnnotationTrackLayout, title : String, hover : AnnotationTrackLayout::Hover?)
      plot_left, top, plot_width = layout.left, layout.top, layout.width
      draw_axis(ctx, plot_left, top, plot_width)
      draw_label(ctx, title, plot_left, top + 4.0, plot_width)
      ctx.save
      ctx.clip_path { |path| path.add_rectangle(plot_left, top, plot_width, layout.height) }
      if notice = layout.track.notice
        draw_notice(ctx, notice, plot_left, top + (layout.track.is_a?(PublicIntervalTrack) ? 21.0 : HEADER_HEIGHT + 12.0), plot_width)
        ctx.restore
        return
      end

      if hover && hover.layout.same?(layout)
        hover.items.each do |item|
          width = Math.max(7.0, item.right - item.left + 4.0)
          draw_box(ctx, (item.left + item.right - width) / 2, item.y - 6, width, 12.0, 0.18, 0.53, 0.84, alpha: 0.26)
        end
      end
      layout.items.each do |item|
        case feature = item.feature
        when PublicInterval
          color = feature.color
          draw_box(ctx, item.left, item.y - 4, Math.max(1.0, item.right - item.left), 8.0,
            ((color >> 16) & 255) / 255.0, ((color >> 8) & 255) / 255.0, (color & 255) / 255.0, alpha: 1.0)
        when GeneModel         then draw_gene(ctx, feature, item, layout)
        when AnnotationFeature then draw_feature(ctx, feature, item)
        end
      end
      ctx.restore
      if layout.hidden > 0
        draw_notice(ctx, D4Plot.t("plot.additional_features", number: layout.hidden), plot_left, top + MAX_HEIGHT - 17, plot_width)
      end
    end

    private def draw_gene(ctx, gene : GeneModel, item : AnnotationTrackLayout::Item, layout : AnnotationTrackLayout)
      x1, x2, y = item.left, item.right, item.y
      draw_line(ctx, x1, x2, y, gene.strand)
      draw_label(ctx, gene.name, x1 + 3.0, y - 18.0, x2 - x1 - 6.0) if x2 - x1 > 34.0
      gene.exons.each do |(first, last)|
        left = layout.x_for(first.to_i64 - 1)
        right = layout.x_for(last.to_i64)
        draw_box(ctx, left, y - 4.0, Math.max(right - left, 1.0), 8.0, 0.12, 0.36, 0.52) if right > left
      end
    end

    private def draw_axis(ctx, x, y, width)
      brush = UIng::Area::Draw::Brush.new(:solid, 0.78, 0.80, 0.82, 1.0)
      ctx.stroke_path(brush, thickness: 1.0) do |path|
        path.new_figure(x, y)
        path.line_to(x + width, y)
      end
    end

    private def draw_notice(ctx, text, x, y, width)
      UIng::Area::AttributedString.open(text) do |attr_str|
        attr_str.set_attribute(UIng::Area::Attribute.new_color(0.45, 0.47, 0.50, 1.0), 0_u64, text.bytesize.to_u64)

        UIng::Area::Draw::TextLayout.open(
          string: attr_str,
          default_font: label_font,
          width: width,
          align: UIng::Area::Draw::TextAlign::Center
        ) do |text_layout|
          ctx.draw_text_layout(text_layout, x, y)
        end
      end
    end

    private def draw_feature(ctx, feature : AnnotationFeature, item : AnnotationTrackLayout::Item)
      x1, x2, y = item.left, item.right, item.y
      feature_width = {x2 - x1, 1.0}.max

      if feature.kind == "exon"
        draw_box(ctx, x1, y - 4.0, feature_width, 8.0, 0.12, 0.36, 0.52)
      else
        draw_line(ctx, x1, x2, y, feature.strand)
        draw_label(ctx, item.name, x1 + 3.0, y - 18.0, feature_width - 6.0) if feature_width > 34.0
      end
    end

    private def draw_line(ctx, x1, x2, y, strand)
      brush = UIng::Area::Draw::Brush.new(:solid, 0.18, 0.28, 0.34, 1.0)
      ctx.stroke_path(brush, thickness: 1.0) do |path|
        path.new_figure(x1, y)
        path.line_to(x2, y)
        if (strand == "+" || strand == "-") && x2 - x1 > 12
          direction = strand == "+" ? 1.0 : -1.0
          tip = strand == "+" ? x2 - 2 : x1 + 2
          path.new_figure(tip - 4 * direction, y - 3)
          path.line_to(tip, y)
          path.line_to(tip - 4 * direction, y + 3)
        end
      end
    end

    private def draw_box(ctx, x, y, width, height, red, green, blue, alpha = 0.9)
      brush = UIng::Area::Draw::Brush.new(:solid, red, green, blue, alpha)
      ctx.fill_path(brush) do |path|
        path.add_rectangle(x, y, width, height)
      end
    end

    private def draw_label(ctx, text, x, y, width)
      # Keep names on one lane; TextLayout otherwise wraps long names across
      # neighbouring features. Strand is drawn on the interval itself.
      characters = Math.max((width / 8).floor.to_i, 2)
      text = text[0, characters - 1] + "…" if text.size > characters
      UIng::Area::AttributedString.open(text) do |attr_str|
        attr_str.set_attribute(UIng::Area::Attribute.new_color(0.15, 0.15, 0.15, 1.0), 0_u64, text.bytesize.to_u64)

        UIng::Area::Draw::TextLayout.open(
          string: attr_str,
          default_font: label_font,
          width: width,
          align: UIng::Area::Draw::TextAlign::Left
        ) do |text_layout|
          ctx.draw_text_layout(text_layout, x, y)
        end
      end
    end

    private def label_font
      @label_font ||= UIng::FontDescriptor.new(size: 11)
    end
  end
end
