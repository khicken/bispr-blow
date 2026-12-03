# Writes every logo file from one geometry, so the Mac, Windows and icon versions cannot drift.
#   python3 design/logo/make-logo.py && swift make-icon.swift
# The mark is a lowercase "b" with three breath lines: the app hears you and blows the words out.
import pathlib, re

ROOT = pathlib.Path(__file__).resolve().parents[2]

# 1024 x 1024 canvas, artwork centered.
STEM = "M148,227 A60,60 0 0 1 268,227 L268,797 A60,60 0 0 1 148,797 Z"
BOWL = ("M178,617 A240,240 0 1 0 658,617 A240,240 0 1 0 178,617 Z "
        "M308,617 A110,110 0 1 1 528,617 A110,110 0 1 1 308,617 Z")
BREATH = "M718,537 L818,487 M738,617 L848,617 M718,697 L818,747"
BREATH_WIDTH = 56
MENU_BOX = "138 159 760 706"  # the artwork's bounds, for the menu bar

VIOLET, PINK = "#6A4CF5", "#FF4F8B"
VIOLET_DARK, PINK_DARK = "#A08CFF", "#FF7DA8"


def mark(body, breath, width=BREATH_WIDTH):
    return (f'<path d="{STEM}" fill="{body}"/>'
            f'<path d="{BOWL}" fill="{body}" fill-rule="evenodd"/>'
            f'<path d="{BREATH}" fill="none" stroke="{breath}" stroke-width="{width}" '
            f'stroke-linecap="round"/>')


def svg(body, view="0 0 1024 1024"):
    w, h = view.split()[2:]
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{view}" width="{w}" height="{h}">'
            f'{body}</svg>\n')


def tile(inner_scale=0.62):
    # Solid, not a gradient: CLAUDE.md keeps gradients off the logo.
    return svg(
        f'<rect x="100" y="100" width="824" height="824" rx="185" fill="{VIOLET}"/>'
        f'<g transform="translate(512,512) scale({inner_scale}) translate(-512,-512)">'
        f'{mark("#FFFFFF", "#FFFFFF")}</g>')


res = ROOT / "Sources/BisprBlow/Resources"
logo = ROOT / "design/logo"
files = {
    res / "Logo_Blue.svg": svg(mark(VIOLET, PINK)),
    res / "Logo_Blue_Dark.svg": svg(mark(VIOLET_DARK, PINK_DARK)),
    # Thicker breath lines in one colour: at 13 pt in the pill, 56 units is under a pixel.
    res / "Logo_Mono.svg": svg(mark("#000000", "#000000", 80)),
    res / "Logo_Menu.svg": svg(mark("#000000", "#000000", 80), MENU_BOX),
    logo / "logo-blue.svg": svg(mark(VIOLET, PINK)),
    logo / "logo-mono.svg": svg(mark("#000000", "#000000", 80)),
    logo / "logo-pink.svg": svg(mark(PINK, VIOLET)),
    logo / "icon-tile-blue.svg": tile(),
    logo / "icon-tile.svg": tile(),
}
for path, text in files.items():
    path.write_text(text)


def xaml_mark(key, body, breath, width=BREATH_WIDTH):
    return f'''  <DrawingImage x:Key="{key}">
    <DrawingImage.Drawing>
      <DrawingGroup>
        <GeometryDrawing Brush="Transparent" Geometry="M0,0 h1024 v1024 h-1024 Z"/>
        <GeometryDrawing Brush="{body}" Geometry="{{StaticResource Bj.Logo.Stem}}"/>
        <GeometryDrawing Brush="{body}" Geometry="{{StaticResource Bj.Logo.Bowl}}"/>
        <GeometryDrawing Geometry="{{StaticResource Bj.Logo.Breath}}">
          <GeometryDrawing.Pen><Pen Brush="{breath}" Thickness="{width}" StartLineCap="Round" EndLineCap="Round"/></GeometryDrawing.Pen>
        </GeometryDrawing>
      </DrawingGroup>
    </DrawingImage.Drawing>
  </DrawingImage>
'''


xaml = ROOT / "windows/UI/Logos.xaml"
text = xaml.read_text()
start = text.index('  <StreamGeometry x:Key="Bj.Logo.')
end = text.index('  <DrawingImage x:Key="Bj.Logo.Google">')
block = (f'  <StreamGeometry x:Key="Bj.Logo.Stem">{STEM}</StreamGeometry>\n'
         f'  <StreamGeometry x:Key="Bj.Logo.Bowl">F0 {BOWL}</StreamGeometry>\n'
         f'  <StreamGeometry x:Key="Bj.Logo.Breath">{BREATH}</StreamGeometry>\n'
         + xaml_mark("Bj.Logo.Blue", VIOLET, PINK)
         + xaml_mark("Bj.Logo.BlueDark", VIOLET_DARK, PINK_DARK)
         + xaml_mark("Bj.Logo.Mono", "#000000", "#000000", 80))
xaml.write_text(text[:start] + block + text[end:])
print("wrote", len(files), "SVGs and", xaml.relative_to(ROOT))
