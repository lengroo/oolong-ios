# App icon

The app icon (`icon-1024.png`, a bold tea leaf in the MaiTungTM/Lagrio
language: flat shapes, diagonal two-tone fold) ships as one base64 file,
`icon-1024.png.b64`, because the push tool only carries text files and the
PNG cannot live in this repo directly. The CI workflow decodes it into
`Resources/Assets.xcassets/AppIcon.appiconset/` before building.

To regenerate the bundle from the drawn icon:

    base64 -w 0 Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png \
      > Resources/AppIcon/icon-1024.png.b64

The drawing script is `~/workspace/tools/draw_oolong_icon.py` (not in the
repo): a parametric leaf on a dark ink ground, rendered 4x and downscaled.
