{% if flag?(:darwin) %}
  @[Link("objc")]
  lib LibDragCursorObjC
    fun objc_getClass(name : UInt8*) : Void*
    fun sel_registerName(name : UInt8*) : Void*
    fun object_getClass(object : Void*) : Void*
    fun class_getMethodImplementation(klass : Void*, selector : Void*) : Void*
  end
{% elsif flag?(:win32) %}
  @[Link("user32")]
  lib LibDragCursorWin32
    {% if flag?(:i386) %} @[CallConvention("X86_StdCall")] {% end %}
    fun load_cursor = LoadCursorW(instance : Void*, name : Void*) : Void*
    {% if flag?(:i386) %} @[CallConvention("X86_StdCall")] {% end %}
    fun get_cursor = GetCursor : Void*
    {% if flag?(:i386) %} @[CallConvention("X86_StdCall")] {% end %}
    fun set_cursor = SetCursor(cursor : Void*) : Void*
  end
{% elsif flag?(:linux) %}
  @[Link("gtk-3")]
  @[Link("gdk-3")]
  @[Link("gobject-2.0")]
  lib LibDragCursorGtk
    fun gtk_get_current_event : Void*
    fun gdk_event_get_window(event : Void*) : Void*
    fun gdk_event_free(event : Void*) : Void
    fun gdk_window_get_display(window : Void*) : Void*
    fun gdk_window_set_cursor(window : Void*, cursor : Void*) : Void
    fun gdk_window_is_destroyed(window : Void*) : Int32
    fun gdk_cursor_new_from_name(display : Void*, name : UInt8*) : Void*
    fun gdk_cursor_new_for_display(display : Void*, cursor_type : Int32) : Void*
    fun g_object_ref(object : Void*) : Void*
    fun g_object_unref(object : Void*) : Void
  end
{% end %}

module D4Plot
  # libui handles mouse capture, but it has no API for changing the pointer.
  # Keep this override on the UI thread and only for the duration of a drag.
  class DragCursor
    @cursor = Pointer(Void).null

    {% if flag?(:linux) %}
      @window = Pointer(Void).null
    {% end %}

    def active? : Bool
      !@cursor.null?
    end

    def show(selecting : Bool) : Nil
      {% if flag?(:darwin) %}
        unless active?
          @cursor = system_cursor(selecting ? "crosshairCursor" : "closedHandCursor")
        end
        if active? && system_cursor("currentCursor") != @cursor
          set_cursor(@cursor)
        end
      {% elsif flag?(:win32) %}
        # uiArea takes mouse capture on button down, so WM_SETCURSOR is not
        # sent during the drag. Set the cursor from the captured mouse event.
        @cursor = system_cursor(selecting ? 32515_u64 : 32646_u64) unless active? # IDC_CROSS / IDC_SIZEALL
        LibDragCursorWin32.set_cursor(@cursor) if active?
      {% elsif flag?(:linux) %}
        return if active?
        # A scrolling uiArea's handle is the outer GtkScrolledWindow. Use
        # the motion event's own window so scrollbars keep their own cursor.
        event = LibDragCursorGtk.gtk_get_current_event
        return if event.null?
        begin
          window = LibDragCursorGtk.gdk_event_get_window(event)
          return if window.null?
          display = LibDragCursorGtk.gdk_window_get_display(window)
          cursor = LibDragCursorGtk.gdk_cursor_new_from_name(display, selecting ? "crosshair" : "grabbing")
          if cursor.null?
            cursor = LibDragCursorGtk.gdk_cursor_new_for_display(display, selecting ? 34 : 52) # GDK_CROSSHAIR / GDK_FLEUR
          end
          return if cursor.null?
          @window = LibDragCursorGtk.g_object_ref(window)
          LibDragCursorGtk.gdk_window_set_cursor(@window, cursor)
          @cursor = cursor # Borrowed from GdkWindow until reset.
          LibDragCursorGtk.g_object_unref(cursor)
        ensure
          LibDragCursorGtk.gdk_event_free(event)
        end
      {% end %}
    end

    def reset : Nil
      return unless active?
      {% if flag?(:darwin) %}
        if system_cursor("currentCursor") == @cursor
          set_cursor(system_cursor("arrowCursor"))
        end
      {% elsif flag?(:win32) %}
        if LibDragCursorWin32.get_cursor == @cursor
          LibDragCursorWin32.set_cursor(system_cursor(32512_u64)) # IDC_ARROW
        end
      {% elsif flag?(:linux) %}
        if LibDragCursorGtk.gdk_window_is_destroyed(@window) == 0
          LibDragCursorGtk.gdk_window_set_cursor(@window, Pointer(Void).null)
        end
        LibDragCursorGtk.g_object_unref(@window)
        @window = Pointer(Void).null
      {% end %}
      @cursor = Pointer(Void).null
    end

    {% if flag?(:darwin) %}
      private def system_cursor(selector : String) : Void*
        receiver = LibDragCursorObjC.objc_getClass("NSCursor")
        sel = LibDragCursorObjC.sel_registerName(selector)
        implementation = LibDragCursorObjC.class_getMethodImplementation(LibDragCursorObjC.object_getClass(receiver), sel)
        Proc(Void*, Void*, Void*).new(implementation, Pointer(Void).null).call(receiver, sel)
      end

      private def set_cursor(cursor : Void*) : Nil
        sel = LibDragCursorObjC.sel_registerName("set")
        implementation = LibDragCursorObjC.class_getMethodImplementation(LibDragCursorObjC.object_getClass(cursor), sel)
        Proc(Void*, Void*, Nil).new(implementation, Pointer(Void).null).call(cursor, sel)
      end
    {% elsif flag?(:win32) %}
      private def system_cursor(resource : UInt64) : Void*
        LibDragCursorWin32.load_cursor(Pointer(Void).null, Pointer(Void).new(resource))
      end
    {% end %}
  end
end
