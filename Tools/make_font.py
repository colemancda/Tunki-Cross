# usage: python Tools/make_font.py TunkiCross.swiftpm/Resources/Fonts/TunkiBlocks.ttf
# Builds "Tunki Blocks", the game's chunky all-caps pixel font, from the bitmaps below: each '#'
# is one square pixel, rows run top to bottom and the last row sits on the baseline. Capitals are
# 7 rows; accented ones add rows above. Lowercase letters draw as capitals. Needs fontTools.
import sys
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

PIXEL = 120          # font units per pixel; capitals are 7 pixels tall
GAP = 1              # pixels between letters
OVERLAP = 2          # units each pixel square reaches into its neighbours, so no seams show

GLYPHS = {
    'A': ".####. ##..## ##..## ###### ##..## ##..## ##..##",
    'B': "#####. ##..## ##..## #####. ##..## ##..## #####.",
    'C': ".####. ##..## ##.... ##.... ##.... ##..## .####.",
    'D': "#####. ##..## ##..## ##..## ##..## ##..## #####.",
    'E': "###### ##.... ##.... #####. ##.... ##.... ######",
    'F': "###### ##.... ##.... #####. ##.... ##.... ##....",
    'G': ".####. ##..## ##.... ##.### ##..## ##..## .#####",
    'H': "##..## ##..## ##..## ###### ##..## ##..## ##..##",
    'I': "#### .##. .##. .##. .##. .##. ####",
    'J': "....## ....## ....## ....## ##..## ##..## .####.",
    'K': "##..## ##.##. ####.. ###... ####.. ##.##. ##..##",
    'L': "##.... ##.... ##.... ##.... ##.... ##.... ######",
    'M': "##...## ###.### ####### ##.#.## ##...## ##...## ##...##",
    'N': "##..## ###.## ###### ##.### ##..## ##..## ##..##",
    'O': ".####. ##..## ##..## ##..## ##..## ##..## .####.",
    'P': "#####. ##..## ##..## #####. ##.... ##.... ##....",
    'Q': ".####. ##..## ##..## ##..## ##.### ##.##. .##.##",
    'R': "#####. ##..## ##..## #####. ####.. ##.##. ##..##",
    'S': ".####. ##..## ##.... .####. ....## ##..## .####.",
    'T': "###### ..##.. ..##.. ..##.. ..##.. ..##.. ..##..",
    'U': "##..## ##..## ##..## ##..## ##..## ##..## .####.",
    'V': "##..## ##..## ##..## ##..## ##..## .####. ..##..",
    'W': "##...## ##...## ##...## ##.#.## ####### ###.### ##...##",
    'X': "##..## ##..## .####. ..##.. .####. ##..## ##..##",
    'Y': "##..## ##..## ##..## .####. ..##.. ..##.. ..##..",
    'Z': "###### ....## ...##. ..##.. .##... ##.... ######",
    'Ñ': ".###.# #.###. ...... ##..## ###.## ###### ##.### ##..## ##..## ##..##",
    '0': ".####. ##..## ##..## ##..## ##..## ##..## .####.",
    '1': ".##. ###. .##. .##. .##. .##. ####",
    '2': ".####. ##..## ....## ..###. .##... ##.... ######",
    '3': ".####. ##..## ....## ..###. ....## ##..## .####.",
    '4': "...### ..#### .##.## ##..## ###### ....## ....##",
    '5': "###### ##.... #####. ....## ....## ##..## .####.",
    '6': ".####. ##.... ##.... #####. ##..## ##..## .####.",
    '7': "###### ....## ...##. ..##.. ..##.. ..##.. ..##..",
    '8': ".####. ##..## ##..## .####. ##..## ##..## .####.",
    '9': ".####. ##..## ##..## .##### ....## ....## .####.",
    '!': "## ## ## ## ## .. ##",
    '?': ".####. ##..## ....## ..###. ..##.. ...... ..##..",
    '.': ".. .. .. .. .. ## ##",
    ',': ".. .. .. .. ## ## #.",
    ':': ".. ## ## .. ## ## ..",
    "'": "## ## #. .. .. .. ..",
    '-': ".... .... .... #### .... .... ....",
    '+': "...... ..##.. ..##.. ###### ..##.. ..##.. ......",
    '/': "....## ....## ...##. ..##.. .##... ##.... ##....",
    '×': "...... ##..## .####. ..##.. .####. ##..## ......",
}
NAMES = {'!': 'exclam', '?': 'question', '.': 'period', ',': 'comma', ':': 'colon', "'": 'quotesingle',
         '-': 'hyphen', '+': 'plus', '/': 'slash', '×': 'multiply', 'Ñ': 'Ntilde'}
SPACE = 4            # pixels
ASCENT = 10 * PIXEL  # room for the tilde over Ñ


def glyph_name(ch):
    return NAMES.get(ch, ch if ch.isalpha() else 'digit' + ch if ch.isdigit() else 'uni%04X' % ord(ch))


def draw(rows):
    pen = TTGlyphPen(None)
    height = len(rows)
    for r, row in enumerate(rows):
        for c, bit in enumerate(row):
            if bit != '#':
                continue
            x0, y0 = c * PIXEL, (height - 1 - r) * PIXEL
            x1, y1 = x0 + PIXEL + OVERLAP, y0 + PIXEL + OVERLAP
            # Clockwise, as TrueType wants filled contours.
            pen.moveTo((x0, y0)); pen.lineTo((x0, y1)); pen.lineTo((x1, y1)); pen.lineTo((x1, y0)); pen.closePath()
    return pen.glyph()


out = sys.argv[1]
order = ['.notdef', 'space']
glyphs = {'.notdef': draw(["####", "#..#", "#..#", "#..#", "#..#", "#..#", "####"]), 'space': TTGlyphPen(None).glyph()}
metrics = {'.notdef': (5 * PIXEL, 0), 'space': (SPACE * PIXEL, 0)}
cmap = {32: 'space'}
for ch, art in GLYPHS.items():
    rows = art.split()
    assert len(rows) >= 7 and len({len(r) for r in rows}) == 1, ch
    name = glyph_name(ch)
    order.append(name)
    glyphs[name] = draw(rows)
    metrics[name] = ((len(rows[0]) + GAP) * PIXEL, 0)
    cmap[ord(ch)] = name
    if ch.isalpha() and ch.lower() != ch:
        cmap[ord(ch.lower())] = name

fb = FontBuilder(1000, isTTF=True)
fb.setupGlyphOrder(order)
fb.setupCharacterMap(cmap)
fb.setupGlyf(glyphs)
fb.setupHorizontalMetrics(metrics)
fb.setupHorizontalHeader(ascent=ASCENT, descent=-240)
fb.setupNameTable({'familyName': 'Tunki Blocks', 'styleName': 'Regular', 'psName': 'TunkiBlocks-Regular',
                   'version': 'Version 1.0', 'copyright': 'Tunki Cross'})
fb.setupOS2(sTypoAscender=ASCENT, sTypoDescender=-240, sTypoLineGap=0, usWinAscent=ASCENT, usWinDescent=240,
            sCapHeight=7 * PIXEL, sxHeight=7 * PIXEL)
fb.setupPost()
fb.save(out)
print('wrote', out, len(order), 'glyphs')
