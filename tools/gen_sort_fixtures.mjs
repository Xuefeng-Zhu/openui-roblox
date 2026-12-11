// Usage: node tools/gen_sort_fixtures.mjs
import { writeFileSync } from 'node:fs';

const cases = [];
const collator = new Intl.Collator('en');
let seed = 0xc011a7e;
function shuffle(input) {
  const copy = [...new Set(input)];
  for (let index = copy.length - 1; index > 0; index--) {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
    const other = seed % (index + 1);
    [copy[index], copy[other]] = [copy[other], copy[index]];
  }
  return copy;
}
function add(name, values, direction = 'asc') {
  const input = shuffle(values);
  const sign = direction === 'desc' ? -1 : 1;
  const expected = [...input].sort((left, right) => sign * collator.compare(left, right));
  cases.push({ name, direction, input, expected });
}
function letters(start, end, script) {
  const matches = new RegExp('\\p{Script=' + script + '}', 'u');
  return Array.from({ length: end - start + 1 }, (_, index) => String.fromCodePoint(start + index))
    .filter(letter => /\p{L}/u.test(letter) && matches.test(letter));
}

const latin = letters(0x41, 0x24f, 'Latin');
const greek = [...letters(0x370, 0x3ff, 'Greek'), ...letters(0x1f00, 0x1fff, 'Greek')];
const cyrillic = [...letters(0x400, 0x52f, 'Cyrillic'), ...letters(0xa640, 0xa69f, 'Cyrillic')];
const punctuation = ' _-–—.,;:!?¿¡“”«»()[]{}@*/\\&#%+±=~$£€¥'.split('');
add('Latin block and canonical spellings', latin.flatMap(letter => [letter, letter.normalize('NFD')]));
add('Greek and polytonic Greek', greek.flatMap(letter => [letter, letter.normalize('NFD')]));
add('Cyrillic and canonical spellings', cyrillic.flatMap(letter => [letter, letter.normalize('NFD')]));
add('punctuation and embedded digits', punctuation.flatMap(mark => [
  mark, 'item' + mark, 'item' + mark + '10', 'item' + mark + '2',
]));
add('case, accents and multiple collation elements', [
  'Ångström', 'Ångström', 'Angstrom', 'ångström', 'AŃGSṮRÕM',
  'ạ́b', 'ạ́b', 'ạ́b', 'áab', 'aáb', 'AAB', 'aab', 'Æsir', 'Aesir', 'æSir',
  'Straße', 'Strasse', 'STRASSE', 'ﬁle', 'file', 'ﬄ', 'ffl', 'ǆ', 'dž', 'ǅ', 'Ǆ',
  'Σίσυφος', 'Σίσυφος', 'σίΣΥΦΟς', 'сы́р', 'Сыр', 'сыр',
  'Ёлка', 'Ёлка', 'елка', 'Йога', 'Йога', 'иога',
  'item10', 'item2', 'item02', 'item١٠', 'item٢',
]);
const crossScript = [...latin.filter((_, index) => index % 7 === 0),
  ...greek.filter((_, index) => index % 7 === 0),
  ...cyrillic.filter((_, index) => index % 7 === 0), ...punctuation.map(mark => mark + '9x')];
add('mixed scripts and descending ties', crossScript.flatMap(value => [value, value.normalize('NFD')]), 'desc');

const fixture = { locale: 'en', icu: process.versions.icu, cases };
writeFileSync(new URL('../tests/fixtures/sort-en.json', import.meta.url), JSON.stringify(fixture) + '\n');
