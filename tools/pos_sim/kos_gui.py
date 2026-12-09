"""kOS GUI widget model used by the hosted simulator and GUI workbench.

This is deliberately a model of the *widget API*, rather than a collection of
HTML controls.  KerboScript creates a tree of boxes and widgets, mutates style
objects in-place, and expects callbacks to run only for user actions.  Keeping
that state here lets the offline simulator execute the real POS GUI source and
lets a renderer be a view of that same tree.

The names and edge cases follow the public kOS GUI contracts: a GUI starts
hidden while children start visible, visibility is inherited from every parent,
``SHOWONLY`` only changes direct children, popup menus have no selection until
one is selected, and slider endpoints are not reordered.
"""

from __future__ import annotations

import itertools

from .pos5_host import KOSObject


_widget_ids = itertools.count(1)


class StyleRectOffset(KOSObject):
    """The four-sided kOS style offset with its H and V convenience suffixes."""

    def __init__(self):
        self.left = 0.0
        self.right = 0.0
        self.top = 0.0
        self.bottom = 0.0

    def get_suffix(self, name):
        name = name.lower()
        if name == "h":
            return self.left
        if name == "v":
            return self.top
        return super().get_suffix(name)

    def set_suffix(self, name, value):
        name = name.lower()
        value = float(value)
        if name == "h":
            self.left = self.right = value
            return
        if name == "v":
            self.top = self.bottom = value
            return
        super().set_suffix(name, value)

    def to_dict(self):
        return {key: getattr(self, key) for key in ("left", "right", "top", "bottom")}


class StyleState(KOSObject):
    def __init__(self):
        self.bg = ""
        self.textcolor = ""


class StyleHost(KOSObject):
    """Mutable per-widget style copied when a widget is created in kOS."""

    def __init__(self, kind="widget"):
        self.kind = kind
        self.hstretch = False
        self.vstretch = False
        self.width = 0.0
        self.height = 0.0
        self.margin = StyleRectOffset()
        self.padding = StyleRectOffset()
        self.border = StyleRectOffset()
        self.overflow = StyleRectOffset()
        self.align = "left"
        self.font = ""
        self.fontsize = 0.0
        self.richtext = True
        self.wordwrap = True
        self.normal = StyleState()
        self.on = StyleState()
        self.hover = StyleState()
        self.hover_on = StyleState()
        self.active = StyleState()
        self.active_on = StyleState()
        self.focused = StyleState()
        self.focused_on = StyleState()

    @property
    def bg(self):
        return self.normal.bg

    @bg.setter
    def bg(self, value):
        self.normal.bg = str(value)

    @property
    def textcolor(self):
        return self.normal.textcolor

    @textcolor.setter
    def textcolor(self, value):
        self.normal.textcolor = str(value)

    def get_suffix(self, name):
        # kOS exposes NORMAL_ON as an alias for ON.  Python cannot express
        # that alias as a regular attribute without losing case-normalization.
        if name.lower() == "normal_on":
            return self.on
        return super().get_suffix(name)

    def to_dict(self):
        return {
            "width": self.width,
            "height": self.height,
            "hstretch": self.hstretch,
            "vstretch": self.vstretch,
            "margin": self.margin.to_dict(),
            "padding": self.padding.to_dict(),
            "border": self.border.to_dict(),
            "overflow": self.overflow.to_dict(),
            "align": self.align,
            "font": self.font,
            "fontsize": self.fontsize,
            "richtext": self.richtext,
            "wordwrap": self.wordwrap,
            "bg": self.bg,
            "textcolor": self.textcolor,
        }


class WidgetHost(KOSObject):
    """Base widget.  It intentionally knows nothing about HTML or layout."""

    def __init__(self, gui, kind, text="", parent=None):
        self.id = f"w{next(_widget_ids)}"
        self.gui = gui
        self.kind = kind
        self.parent = parent
        self.visible = True
        self.enabled = True
        self.disposed = False
        self.style = StyleHost(kind)
        self.text = "" if text is None else str(text)
        self.image = ""
        self.tooltip = ""

    @property
    def hasparent(self):
        return self.parent is not None

    @property
    def actually_visible(self):
        if self.disposed or not self.visible:
            return False
        return self.parent.actually_visible if self.parent is not None else True

    def show(self):
        if not self.disposed:
            self.visible = True

    def hide(self):
        self.visible = False

    def dispose(self):
        self.visible = False
        self.disposed = True

    def to_dict(self):
        return {
            "id": self.id,
            "kind": self.kind,
            "text": self.text,
            "image": self.image,
            "visible": self.visible,
            "actuallyVisible": self.actually_visible,
            "enabled": self.enabled,
            "disposed": self.disposed,
            "style": self.style.to_dict(),
        }


class BoxHost(WidgetHost):
    def __init__(self, gui, kind="vbox", parent=None, text=""):
        super().__init__(gui, kind, text, parent)
        self.widgets = []

    def _append(self, widget):
        self.widgets.append(widget)
        return widget

    def addhbox(self):
        return self._append(BoxHost(self.gui, "hbox", self))

    def addvbox(self):
        return self._append(BoxHost(self.gui, "vbox", self))

    def addhlayout(self):
        return self._append(BoxHost(self.gui, "hlayout", self))

    def addvlayout(self):
        return self._append(BoxHost(self.gui, "vlayout", self))

    def addlabel(self, text=""):
        return self._append(LabelHost(self.gui, text, self))

    def addbutton(self, text=""):
        return self._append(ButtonHost(self.gui, text, self))

    def addtextfield(self, text=""):
        return self._append(TextFieldHost(self.gui, text, self))

    def addpopupmenu(self):
        return self._append(PopupMenuHost(self.gui, parent=self))

    def addhslider(self, value, minimum, maximum):
        return self._append(SliderHost(self.gui, "hslider", value, minimum, maximum, self))

    def addvslider(self, value, minimum, maximum):
        return self._append(SliderHost(self.gui, "vslider", value, minimum, maximum, self))

    def addspacing(self, amount=0):
        return self._append(SpacingHost(self.gui, amount, self))

    def showonly(self, widget):
        """kOS SHOWONLY changes direct children, not grandchildren."""
        for child in self.widgets:
            child.visible = child is widget and not child.disposed

    def walk(self):
        for child in self.widgets:
            yield child
            if isinstance(child, BoxHost):
                yield from child.walk()

    def to_dict(self):
        result = super().to_dict()
        result["children"] = [child.to_dict() for child in self.widgets]
        return result


class LabelHost(WidgetHost):
    def __init__(self, gui, text="", parent=None):
        super().__init__(gui, "label", text, parent)


class ButtonHost(WidgetHost):
    def __init__(self, gui, text="", parent=None):
        super().__init__(gui, "button", text, parent)
        self.onclick = None
        self.toggle = False
        self.pressed = False

    def activate(self):
        if self.disposed or not self.enabled:
            return
        if self.toggle:
            self.pressed = not self.pressed
        if callable(self.onclick):
            self.onclick()

    def to_dict(self):
        result = super().to_dict()
        result.update({"toggle": self.toggle, "pressed": self.pressed, "interactive": True})
        return result


class TextFieldHost(WidgetHost):
    def __init__(self, gui, text="", parent=None):
        super().__init__(gui, "textfield", text, parent)

    def to_dict(self):
        result = super().to_dict()
        result["interactive"] = True
        return result


class PopupMenuHost(ButtonHost):
    def __init__(self, gui, parent=None):
        super().__init__(gui, "", parent)
        self.kind = "popupmenu"
        self.options = []
        self.optionsuffix = "tostring"
        self.value = ""
        self.index = -1
        self.changed = False
        self.onchange = None
        self.maxvisible = 15

    def addoption(self, value):
        self.options.append(value)

    def clear(self):
        self.options.clear()
        self.value = ""
        self.index = -1
        self.changed = False

    def choose(self, value):
        if self.disposed or not self.enabled:
            return
        try:
            index = self.options.index(value)
        except ValueError:
            self.value = ""
            self.index = -1
        else:
            self.value = self.options[index]
            self.index = index
        self.changed = True
        if callable(self.onchange):
            self.onchange(self.value)

    def get_suffix(self, name):
        if name.lower() == "changed":
            changed = self.changed
            self.changed = False
            return changed
        return super().get_suffix(name)

    def set_suffix(self, name, value):
        name = name.lower()
        if name == "value":
            # Script assignments choose without firing ONCHANGE, matching
            # kOS's distinction between a script mutation and user input.
            try:
                self.index = self.options.index(value)
                self.value = self.options[self.index]
            except ValueError:
                self.index = -1
                self.value = ""
            return
        if name == "index":
            index = int(value)
            if index < 0 or index >= len(self.options):
                self.index = -1
                self.value = ""
            else:
                self.index = index
                self.value = self.options[index]
            return
        super().set_suffix(name, value)

    def to_dict(self):
        result = super().to_dict()
        result.update(
            {
                "options": [str(item) for item in self.options],
                "value": str(self.value),
                "index": self.index,
                "changed": self.changed,
            }
        )
        return result


class SliderHost(WidgetHost):
    def __init__(self, gui, kind, value, minimum, maximum, parent=None):
        super().__init__(gui, kind, "", parent)
        self.value = float(value)
        self.min = float(minimum)
        self.max = float(maximum)
        self.onchange = None

    def choose(self, value):
        if self.disposed or not self.enabled:
            return
        # kOS permits a reversed MIN/MAX; preserve the supplied endpoints.
        low, high = sorted((self.min, self.max))
        self.value = min(high, max(low, float(value)))
        if callable(self.onchange):
            self.onchange(self.value)

    def to_dict(self):
        result = super().to_dict()
        result.update({"value": self.value, "min": self.min, "max": self.max, "interactive": True})
        return result


class SpacingHost(WidgetHost):
    def __init__(self, gui, amount, parent=None):
        super().__init__(gui, "spacing", "", parent)
        self.amount = float(amount)

    def to_dict(self):
        result = super().to_dict()
        result["amount"] = self.amount
        return result


class GuiHost(BoxHost):
    """Outer kOS GUI window.  It is the only widget initially hidden."""

    def __init__(self, host, width=0, height=0):
        self.host = host
        self.x = 0.0
        self.y = 0.0
        self.draggable = True
        self.extradelay = 0.0
        self.tooltip = ""
        super().__init__(self, "gui", None, "")
        self.style.width = float(width or 0)
        self.style.height = float(height or 0)
        self.visible = False

    @property
    def width(self):
        return self.style.width

    @width.setter
    def width(self, value):
        self.style.width = float(value)

    @property
    def height(self):
        return self.style.height

    @height.setter
    def height(self, value):
        self.style.height = float(value)

    def show(self):
        super().show()
        # Preserve the mission harness's existing exact-node approval hook.
        for widget in self.walk():
            if widget.text == "Execute this node" and callable(getattr(widget, "onclick", None)):
                self.host.autoapproved_nodes += 1
                widget.onclick()
                break

    def walk(self):
        yield from super().walk()

    def find(self, widget_id):
        if self.id == widget_id:
            return self
        return next((widget for widget in self.walk() if widget.id == widget_id), None)

    def to_dict(self):
        result = super().to_dict()
        result.update({"x": self.x, "y": self.y, "draggable": self.draggable, "extradelay": self.extradelay})
        return result
