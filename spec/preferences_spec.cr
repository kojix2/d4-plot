require "./spec_helper"
require "../src/d4_plot/preferences"

private def with_preferences_path(&)
  File.tempfile("d4-plot-settings", ".json") do |file|
    path = file.path
    # Windows cannot atomically replace a destination while another handle
    # keeps it open. Production preference files are not held open this way.
    file.close
    yield path
  end
end

describe D4Plot::Preferences do
  {% unless flag?(:win32) || flag?(:darwin) %}
    it "ignores empty and relative XDG config directories" do
      previous = ENV["XDG_CONFIG_HOME"]?
      fallback = File.join(Path.home, ".config", "d4-plot", "settings.json")
      begin
        ENV["XDG_CONFIG_HOME"] = ""
        D4Plot::Preferences.default_path.should eq(fallback)

        ENV["XDG_CONFIG_HOME"] = "relative-config"
        D4Plot::Preferences.default_path.should eq(fallback)
      ensure
        if previous
          ENV["XDG_CONFIG_HOME"] = previous
        else
          ENV.delete("XDG_CONFIG_HOME")
        end
      end
    end
  {% end %}

  it "persists an explicit locale" do
    with_preferences_path do |path|
      preferences = D4Plot::Preferences.new(path, "ja")
      preferences.save

      loaded = D4Plot::Preferences.load(path)
      loaded.locale.should eq("ja")
      loaded.path.should eq(path)
    end
  end

  it "treats invalid or malformed preferences as system default" do
    with_preferences_path do |path|
      File.write(path, %({"locale":"not-supported"}))
      D4Plot::Preferences.load(path).locale.should be_nil

      File.write(path, "not json")
      D4Plot::Preferences.load(path).locale.should be_nil

      File.write(path, "[]")
      D4Plot::Preferences.load(path).locale.should be_nil
    end
  end

  it "restores display and layout preferences without initializing the GUI" do
    with_preferences_path do |path|
      preferences = D4Plot::Preferences.new(path, "ja")
      settings = preferences.settings
      settings.toolbar_display_mode = UIng::Toolbar::DisplayMode::TextOnly
      settings.plot_color = {0.1, 0.2, 0.3, 0.8}
      settings.point_count = 512
      settings.annotation_feature_limit = 123
      settings.public_annotation_source = "ensembl"
      settings.use_sum_index = false
      settings.show_axis_ticks = false
      settings.x_axis_scaled_units = !settings.x_axis_scaled_units?
      settings.y_min = -5.0
      settings.y_max = 25.0
      settings.y_axis_from_zero = false
      settings.h_lines = [1.0, 2.0]
      preferences.height_index = 2
      preferences.shared_y = true
      preferences.sidebar_visible = false
      preferences.save
      loaded = D4Plot::Preferences.load(path)
      loaded.locale.should eq("ja")
      loaded.settings.to_json.should eq(settings.to_json)
      loaded.settings.use_sum_index?.should be_false
      loaded.settings.show_axis_ticks?.should be_false
      loaded.height_index.should eq(2)
      loaded.shared_y?.should be_true
      loaded.sidebar_visible?.should be_false
    end
  end

  it "keeps sensible defaults for old files and validates individual display fields" do
    with_preferences_path do |path|
      File.write(path, %({"locale":"ja"}))
      old = D4Plot::Preferences.load(path)
      old.settings.toolbar_display_mode.should eq(UIng::Toolbar::DisplayMode::IconAndTextVertical)
      old.settings.public_annotation_source.should eq("ucsc")
      old.settings.x_axis_scaled_units?.should eq(D4Plot::PlotSettings.new.x_axis_scaled_units?)
      old.height_index.should eq(2)
      old.sidebar_visible?.should be_true

      File.write(path, %({"locale":"ja","track_height":99,"shared_y":"yes","display":{"point_count":-1,"annotation_feature_limit":100,"public_annotation_source":"invalid","toolbar_display_mode":"invalid","plot_color":[1,2,3,4],"y_min":5,"y_max":1,"h_lines":[2,"bad",1,2]}}))
      loaded = D4Plot::Preferences.load(path)
      loaded.locale.should eq("ja")
      loaded.settings.point_count.should eq(old.settings.point_count)
      loaded.settings.annotation_feature_limit.should eq(100)
      loaded.settings.public_annotation_source.should eq("ucsc")
      loaded.settings.plot_color.should eq(old.settings.plot_color)
      loaded.settings.y_min.should be_nil
      loaded.settings.y_max.should be_nil
      loaded.settings.h_lines.should eq([1.0, 2.0])
      loaded.height_index.should eq(2)
      loaded.shared_y?.should be_false
    end
  end
end
