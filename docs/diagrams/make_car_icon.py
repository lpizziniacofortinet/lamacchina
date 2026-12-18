"""Draws a simple, generic top-down open-wheel race car icon (256x256 PNG)."""
import sys
import cairocffi as cairo

out = sys.argv[1] if len(sys.argv) > 1 else "icons/race-car.png"
S = 256
surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, S, S)
c = cairo.Context(surf)


def rrect(x, y, w, h, r):
    c.new_sub_path()
    c.arc(x + w - r, y + r, r, -1.5708, 0)
    c.arc(x + w - r, y + h - r, r, 0, 1.5708)
    c.arc(x + r, y + h - r, r, 1.5708, 3.1416)
    c.arc(x + r, y + r, r, 3.1416, 4.7124)
    c.close_path()


dark = (0.13, 0.15, 0.19)
blue = (0.0, 0.47, 0.84)   # Azure-like blue body
light = (0.85, 0.9, 0.96)

# Wheels
c.set_source_rgb(*dark)
for x, y in [(54, 52), (176, 52), (50, 162), (180, 162)]:
    rrect(x, y, 30, 50, 7)
    c.fill()

# Front wing and rear wing
c.set_source_rgb(*dark)
rrect(50, 22, 156, 18, 5); c.fill()
rrect(66, 220, 124, 20, 5); c.fill()

# Body: nose, sidepods, engine cover
c.set_source_rgb(*blue)
c.move_to(118, 30); c.line_to(138, 30); c.line_to(146, 110); c.line_to(110, 110); c.close_path(); c.fill()
rrect(86, 104, 84, 96, 22); c.fill()
rrect(112, 196, 32, 28, 8); c.fill()

# Cockpit / halo
c.set_source_rgb(*light)
rrect(115, 112, 26, 40, 12); c.fill()
c.set_source_rgb(*dark)
c.set_line_width(5)
c.arc(128, 128, 17, 3.1416, 6.2832); c.stroke()

surf.write_to_png(out)
print("wrote", out)
