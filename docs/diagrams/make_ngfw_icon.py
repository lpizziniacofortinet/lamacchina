"""Draws a neutral next-generation-firewall appliance icon (256x256 PNG).

Used for FortiGate nodes until the official FortiGate icon from Fortinet's
icon library is saved as icons/fortigate.png (architecture.py prefers it).
"""
import sys
import cairocffi as cairo

out = sys.argv[1] if len(sys.argv) > 1 else "icons/ngfw-appliance.png"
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


chassis = (0.22, 0.25, 0.30)
port = (0.55, 0.60, 0.66)
led = (0.30, 0.78, 0.45)
shield = (0.0, 0.47, 0.84)

# 1U appliance chassis
c.set_source_rgb(*chassis)
rrect(16, 150, 224, 62, 10)
c.fill()
# Ports
c.set_source_rgb(*port)
for i in range(8):
    rrect(100 + i * 16, 166, 12, 12, 2)
    c.fill()
for i in range(8):
    rrect(100 + i * 16, 184, 12, 12, 2)
    c.fill()
# Status LEDs
c.set_source_rgb(*led)
for i in range(3):
    c.arc(36 + i * 16, 181, 5, 0, 6.2832)
    c.fill()

# Shield above the appliance
c.set_source_rgb(*shield)
c.move_to(128, 18)
c.line_to(186, 40)
c.curve_to(186, 92, 164, 122, 128, 140)
c.curve_to(92, 122, 70, 92, 70, 40)
c.close_path()
c.fill()
# Check mark
c.set_source_rgb(1, 1, 1)
c.set_line_width(12)
c.set_line_cap(cairo.LINE_CAP_ROUND)
c.set_line_join(cairo.LINE_JOIN_ROUND)
c.move_to(103, 78)
c.line_to(122, 97)
c.line_to(155, 62)
c.stroke()

surf.write_to_png(out)
print("wrote", out)
