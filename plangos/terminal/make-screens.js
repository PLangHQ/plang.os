// Writes the terminal screens (screens/*.txt, logo.txt): they hold the console's colour codes, which an editor does not
// show. Run with node from this folder after changing a screen here; the text files are what plang uses.
//
// Layout (Scriban templates): the puffin on the left (logo.txt, 28 x 22 cells, 8 colours), a body on the right, both
// centred on the console's size (cols and rows, read by the Size goal). screens/frame.txt does the placing; every other
// screen is only the body: its lines, with colour codes. The colour numbers are the puffin's palette:
//   0 slate (background)  1 near black  2 white  3 light grey  4 teal  5 dark teal  6 orange  7 brown
const fs = require("fs");
const E = "\x1b";
const old = fs.readFileSync("screens/start.txt", "utf8");
// the logo is kept in its own file; the first version of start.txt carried it: take it from there once
let logo;
if (fs.existsSync("logo.txt")) logo = fs.readFileSync("logo.txt", "utf8");
else {
  const rows = old.split("\n").filter(l => l.includes("▀") || l.includes("▄") || l.includes("█"));
  logo = rows.map(l => l.replace(/\x1b\]P[0-9a-f]{7}|\x1b\[2J|\x1b\[H|\x1b\]R/g, "").replace(/\x1b\[0m$/, "")).join("\n");
}
const pal = ["303a50", "080808", "f4f6f6", "b4c4c8", "70b4ac", "36766c", "f69214", "be681a"].map((c, i) => `${E}]P${i}${c}`).join("");
const WHITE = `${E}[32;40m`, GREY = `${E}[33;40m`, TEAL = `${E}[34;40m`, ORANGE = `${E}[36;40m`;
// a blank line carries a colour code: an empty line between two others is lost somewhere in the template's handling
const w = (name, text) => fs.writeFileSync("screens/" + name + ".txt", name === "frame" ? text : text.replace(/\n(?=\n)/g, `\n${GREY}`));
// who is asked about: the call's parameter "identity". Its variable %identity% is empty in a template (the system's own
// %Identity% answers to that name), so it is taken from the call itself
const WHO = `{{~ who = "" ~}}{{~ for p in request.parameters ~}}{{~ if p.Key == "identity" ~}}{{~ who = p.Value ~}}{{~ end ~}}{{~ end ~}}`;

fs.writeFileSync("logo.txt", logo);

// the frame: puffin | body, centred. cols and rows are the console's size; body is the lines of the screen.
w("frame",
  `${pal}${E}[0;32;40m${E}[2J${E}[H` +
  `{{~ cols = cols | string.to_int ~}}{{~ rows = rows | string.to_int ~}}` +
  `{{~ left = logo | string.split "\\n" ~}}{{~ right = body | string.split "\\n" ~}}` +
  `{{~ height = left.size > right.size ? left.size : right.size ~}}` +
  `{{~ pad = (cols - 98) // 2 ~}}{{~ if pad < 0 ; pad = 0 ; end ~}}` +
  `{{~ top = (rows - height) // 2 ~}}{{~ if top < 0 ; top = 0 ; end ~}}` +
  `{{~ lo = (height - left.size) // 2 ~}}{{~ ro = (height - right.size) // 2 ~}}` +
  `{{~ margin = "" | string.pad_left pad ~}}{{~ blank = "" | string.pad_left 28 ~}}{{~ gap = "" | string.pad_left 4 ~}}` +
  `${E}[{{ top + 1 }};1H` +
  `{{~ for i in 0..(height - 1) ~}}` +
  `{{ margin }}{{ if i >= lo && i - lo < left.size }}{{ left[i - lo] }}${E}[0;32;40m{{ else }}{{ blank }}{{ end }}{{ gap }}` +
  `{{ if i >= ro && i - ro < right.size }}{{ right[i - ro] }}{{ end }}${E}[0;32;40m{{ if i < height - 1 }}\n{{ end }}` +
  `{{~ end ~}}` +
  // the cursor stays at the end of the body's last line: that is where a typed answer goes
  `{{~ lastLine = right[right.size - 1] ~}}${E}[{{ top + ro + right.size }};{{ pad + 28 + 4 + (lastLine | string.size) + 1 }}H`);

w("start", `\n${WHITE}plangOS\n${GREY}Starting...`);

// the QR code, two rows of modules in one row of cells (half blocks), black on a white card
w("pair",
  // the blank lines next to the card end (or start) in a colour code: the ~ of a tag eats white space only, and it
  // would eat a blank line that ends the text before it
  `${WHITE}plangOS\n${GREY}Connect your admin\n\n${GREY}` +
  `{{~ rowsOfModules = qr.Ascii | string.split "\\n" ~}}{{~ n = rowsOfModules.size ~}}` +
  `{{~ columns = (rowsOfModules[0] | string.size) // 2 ~}}` +
  `{{~ for i in 0..(n - 1) ~}}{{~ if i % 2 == 0 ~}}` +
  `{{~ upper = rowsOfModules[i] ~}}{{~ lower = i + 1 < n ? rowsOfModules[i + 1] : "" ~}}{{~ line = "" ~}}` +
  `{{~ for c in 0..(columns - 1) ~}}` +
  `{{~ t = (upper | string.slice (c * 2) 1) == "█" ~}}{{~ b = (lower | string.slice (c * 2) 1) == "█" ~}}` +
  `{{~ line = line + (t ? (b ? "█" : "▀") : (b ? "▄" : " ")) ~}}` +
  `{{~ end ~}}` +
  `{{ "" | string.pad_left ((66 - columns) // 2) }}${E}[31;42m{{ line }}${E}[32;40m\n` +
  `{{~ end ~}}{{~ end ~}}` +
  `${GREY}\n${GREY}Scan the code with your admin, or use this address:\n` +
  // one line: an address on two lines cannot be copied (the line break comes with it)
  `${TEAL}{{ address }}`);

w("ask",
  `${WHO}${WHITE}Someone wants to be this machine's admin\n\n` +
  `${TEAL}{{ who }}\n\n` +
  `${GREY}The admin can do anything on this machine.\n\n` +
  `${WHITE}Accept as admin?  Type yes or no: `);

w("paired",
  `${WHO}${WHITE}Welcome to plangOS\n\n` +
  `${GREY}This machine's admin:\n` +
  `${TEAL}{{ who }}\n\n` +
  `${GREY}To remove the admin, type remove and press Enter.\n\n` +
  `${WHITE}> `);

w("wifi",
  `${WHITE}No network\n${GREY}Plug in a cable, or choose a Wi-Fi network.\n` +
  `${ORANGE}{{ problem | regex.replace '(?s)Command:.*?(?=Error:)' '' }}\n\n` +
  `${GREY}signal:security:name\n${TEAL}{{ networks | string.split "\\n" | array.limit 12 | array.join "\\n${TEAL}" }}\n\n` +
  `${GREY}Type the name of the network and press Enter\n(empty: look again)\n${WHITE}Network: `);

w("password", `${WHITE}Wi-Fi: {{ choice.ssid }}\n\n${GREY}Type the password (it is not shown) and press Enter\n${WHITE}Password: `);
