// Makes plangos-console.psf.gz: Debian's Lat15-Terminus16 console font (8x16, Latin-1 + Icelandic letters, Terminus by
// Dimitar Zhekov, SIL Open Font License 1.1) with the two half blocks the terminal screens draw with, U+2580 (upper half) and
// U+2584 (lower half). Debian's console fonts have the full block but not these two (a console shows ♦ for a character its
// font lacks), and the fonts that have them have no Icelandic letters.
//   node make-console-font.js <Lat15-Terminus16.psf.gz> <out plangos-console.psf.gz>
// The source font: /usr/share/consolefonts/ in the Debian package console-setup-linux (trixie: 1.242~deb13u1).
const fs = require("fs"), zlib = require("zlib");
const [,, src, out] = process.argv;
const b = zlib.gunzipSync(fs.readFileSync(src));

// read: glyph bitmaps and, per glyph, its unicode table entries (as they are written)
let glyphs = [], tables = [], height, width = 8;
if (b.readUInt16LE(0) === 0x0436) { // PSF1
    const mode = b[2]; height = b[3]; const n = (mode & 1) ? 512 : 256;
    if (!(mode & 6)) throw new Error("no unicode table");
    for (let i = 0; i < n; i++) glyphs.push(b.subarray(4 + i * height, 4 + (i + 1) * height));
    let o = 4 + n * height, cur = [];
    while (o + 1 < b.length && tables.length < n) {
        const v = b.readUInt16LE(o); o += 2;
        if (v === 0xffff) { tables.push(cur); cur = []; } else cur.push(v);   // sequences (0xFFFE...) are kept as they are
    }
    if (tables.some(t => t.includes(0xfffe))) throw new Error("sequences in the table: not handled");
} else if (b.readUInt32LE(0) === 0x864ab572) { // PSF2
    const hs = b.readUInt32LE(8), flags = b.readUInt32LE(12), n = b.readUInt32LE(16), sz = b.readUInt32LE(20);
    height = b.readUInt32LE(24); width = b.readUInt32LE(28);
    if (!(flags & 1)) throw new Error("no unicode table");
    for (let i = 0; i < n; i++) glyphs.push(b.subarray(hs + i * sz, hs + (i + 1) * sz));
    let o = hs + n * sz, cur = [];
    while (o < b.length && tables.length < n) {
        const c = b[o];
        if (c === 0xff) { tables.push(cur); cur = []; o++; continue; }
        if (c === 0xfe) throw new Error("sequences in the table: not handled");
        let cp, l;
        if (c < 0x80) { cp = c; l = 1; } else if (c < 0xe0) { cp = ((c & 31) << 6) | (b[o + 1] & 63); l = 2; }
        else if (c < 0xf0) { cp = ((c & 15) << 12) | ((b[o + 1] & 63) << 6) | (b[o + 2] & 63); l = 3; } else throw new Error("bad table");
        cur.push(cp); o += l;
    }
} else throw new Error("not a PSF font");
if (width !== 8) throw new Error("expected 8 pixels wide");

// two new glyphs at the end
const half = (top) => { const g = Buffer.alloc(height); for (let y = 0; y < height; y++) g[y] = (y < height / 2) === top ? 0xff : 0; return g; };
glyphs.push(half(true)); tables.push([0x2580]);
glyphs.push(half(false)); tables.push([0x2584]);

// write PSF2
const utf8 = cp => cp < 0x80 ? [cp] : cp < 0x800 ? [0xc0 | cp >> 6, 0x80 | cp & 63] : [0xe0 | cp >> 12, 0x80 | (cp >> 6) & 63, 0x80 | cp & 63];
const head = Buffer.alloc(32);
head.writeUInt32LE(0x864ab572, 0); head.writeUInt32LE(0, 4); head.writeUInt32LE(32, 8); head.writeUInt32LE(1, 12);
head.writeUInt32LE(glyphs.length, 16); head.writeUInt32LE(height, 20); head.writeUInt32LE(height, 24); head.writeUInt32LE(width, 28);
const table = Buffer.from(tables.flatMap(t => [...t.flatMap(utf8), 0xff]));
fs.writeFileSync(out, zlib.gzipSync(Buffer.concat([head, ...glyphs, table]), { level: 9 }));
console.log(`${glyphs.length} glyphs, ${height} high; ${tables.flat().length} characters`);
