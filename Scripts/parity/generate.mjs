// Records fast-justify's own output for Tests/TypographyCoreTests/Fixtures/parity.json, so the
// Swift port can be checked against the JavaScript library line for line.
//
//   git clone https://github.com/aidenybai/fast-justify /tmp/fast-justify
//   Scripts/parity/generate.sh /tmp/fast-justify
import { readFileSync, writeFileSync } from "node:fs";

const fj = await import(process.argv[3]);
const CORPORA = `${process.argv[4]}/packages/fast-justify/bench/corpora/`;
const width = (c) => {
  const code = c.codePointAt(0);
  if (c === " " || c === " ") return 4.25;
  if (code === 0xad) return 0;
  return 5 + ((code * 7919) % 13) * 0.5;
};
const KERN = { Te: -0.8, To: -0.9, AV: -1.2, "y.": -0.6, "r,": -0.4, "e ": -0.2, " T": -0.3, "o ": -0.1, "f ": 0.3, " A": -0.25 };
const measurePlain = (text) => {
  const chars = [...text];
  let total = 0;
  for (let i = 0; i < chars.length; i++) {
    total += width(chars[i]);
    if (i > 0) total += KERN[chars[i - 1] + chars[i]] ?? 0;
  }
  return total;
};
const measureStyled = (text, style) =>
  style === "code" ? [...text].length * 6 : style === "italic" ? measurePlain(text) * 0.95 : measurePlain(text);

const paragraphs = [];
for (const file of ["gatsby.txt", "moby-dick.txt", "walden.txt", "pride-and-prejudice.txt", "blog.txt", "origin-of-species.txt"]) {
  const parts = readFileSync(CORPORA + file, "utf8").split(/\n\s*\n/).map((p) => p.trim()).filter((p) => p.length > 0);
  paragraphs.push(parts[0], parts.reduce((a, b) => (b.length > a.length && b.length < 1200 ? b : a), ""));
}
paragraphs.push(
  "“Quoted opening,” she said—then paused… and left. Done!",
  "A well-known state-of-the-art self‑contained co-operation, with x-ray vision.",
  "Soft­hyphen­ated words like extra­ordinary and incom­prehensible appear here twice: extra­ordinary.",
  "Keep these together but let the rest of this sentence wrap as it pleases, please.",
  "Supercalifragilisticexpialidocious antidisestablishmentarianism pneumonoultramicroscopicsilicovolcanoconiosis.",
  "Tiny.",
  "To be, or not to be, that is the question: Whether ’tis nobler in the mind to suffer the slings and arrows of outrageous fortune.",
  "Café crème brûlée naïve façade résumé — Ünïcödé text with é combining marks and emoji 👩‍👩‍👧 here.",
  "Line\twith\ttabs\nand newlines\n\nand  double  spaces.",
);

const WIDTHS = [90, 160, 260, 400];
const OPTIONS = [
  {},
  { mode: "strict" },
  { lineCount: "ragged" },
  { letterSpacing: 0, hangPunctuation: 0, hangQuotes: 0 },
  { stretch: 0.3, shrink: 0.1, lastLineFill: 0.8 },
];

const lineOut = (line) => [
  line.start, line.end, line.startOffset ?? -1, line.endOffset ?? -1, line.isHyphenated ? 1 : 0,
  line.wordSpacing, line.letterSpacing, line.startHang, line.endHang, line.residual, line.fitness, line.demerits,
];
const run = (prepared, measure, options) => {
  try {
    const layout = fj.breakLines(prepared, measure, options);
    return { demerits: layout.demerits, lines: layout.lines.map(lineOut), texts: layout.lines.map((l) => fj.getLineText(prepared, l)) };
  } catch (error) {
    return { error: error.message };
  }
};

const cases = [];
paragraphs.forEach((text, textIndex) => {
  const base = fj.prepare(text, measurePlain);
  const hyph = fj.addHyphenation(base, fj.hyphenateEnglish, measurePlain);
  const kern = fj.addKerning(hyph, measurePlain);
  const variants = { base, hyph, kern };
  for (const [variant, prepared] of Object.entries(variants)) {
    for (const w of WIDTHS) {
      for (const [optionIndex, options] of OPTIONS.entries()) {
        if (optionIndex > 0 && variant === "kern") continue;
        cases.push({ text: textIndex, variant, widths: [w], options: optionIndex, result: run(prepared, w, options) });
      }
    }
    cases.push({ text: textIndex, variant, widths: [140, 200, 260], options: 0, result: run(prepared, [140, 200, 260], {}) });
    cases.push({ text: textIndex, variant, widths: [260], options: 5, result: run(prepared, 260, { lineCount: 3 }) });
  }
});
OPTIONS.push({ lineCount: 3 });

const runs = [
  [{ text: "Call me " }, { text: "Ishmael", style: "italic" }, { text: ". Some years ago—never mind how long precisely—having " }, { text: "little or no money", style: "italic" }, { text: " in my purse, I thought I would sail about." }],
  [{ text: "Run " }, { kind: "unbreakable", text: "pnpm run build", style: "code", startEdge: 4, endEdge: 4 }, { text: " before you push, and then run " }, { kind: "unbreakable", text: "pnpm test", style: "code", startEdge: 4, endEdge: 4 }, { text: " to check that everything still works as expected." }],
];
const runCases = [];
runs.forEach((input, runIndex) => {
  const base = fj.prepare(input, measureStyled);
  const kern = fj.addKerning(fj.addHyphenation(base, fj.hyphenateEnglish, measureStyled), measureStyled);
  for (const [variant, prepared] of Object.entries({ base, kern })) {
    for (const w of [70, 120, 180, 260]) {
      runCases.push({ runs: runIndex, variant, widths: [w], result: run(prepared, w, {}) });
    }
  }
});

const words = [...new Set(paragraphs.join(" ").split(/\s+/))].slice(0, 2000);
const spanishWords = ["electrodoméstico", "murciélago", "paralelepípedo", "otorrinolaringología", "¿Qué?", "Constantinopla", "anticonstitucionalmente"];
const hyphenation = {
  english: words.map((w) => fj.hyphenateEnglish(w)),
  englishWords: words,
  spanish: spanishWords.map((w) => fj.hyphenateSpanish(w)),
  spanishWords,
  galician: spanishWords.map((w) => fj.hyphenateGalician(w)),
};

writeFileSync(process.argv[2], JSON.stringify({ paragraphs, runs, options: OPTIONS, cases, runCases, hyphenation }));
console.log(cases.length, "cases,", runCases.length, "run cases,", cases.filter((c) => c.result.error).length, "errors");
