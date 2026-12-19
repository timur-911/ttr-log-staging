// Run: used by tests/csdm-extract.test.js
'use strict';
// Synthetic page models for the CSDM extractor.
//
// These are the normalised text model the extractor consumes, not PDFs, so the
// tests need no PDF engine and run in milliseconds. Every name here is invented.
// Real umpire schedules carry the names of real officials and stay out of this
// repository; what the fixtures reproduce is their geometry.
//
// Each fixture mirrors the structure of one layout family observed in the
// corpus, and each exists because that structure once produced wrong output.

const it = (text, x, y, w = 20, h = 8) => ({ text, x, y, w, h });
const page = (n, items, width = 792, height = 612) => ({ page: n, width, height, rotate: 0, items });

// A. Numeric grid, roster printed to the right of it on the same rows.
const numericGridRosterRight = [page(1, [
  it('Start', 169, 100), it('T1', 220, 100), it('T2', 263, 100), it('T3', 305, 100), it('CA', 474, 100),
  it('starting at', 103, 112), it('10:30', 167, 112),
  it('8,7', 219, 112), it('12', 263, 112), it('1', 309, 112), it('3', 478, 112),
  it('2', 564, 112), it('DEMO Alpha', 589, 112, 60), it('AAA', 697, 112),
  it('followed by', 103, 126), it('11:05', 167, 126),
  it('10,6', 216, 126), it('5', 266, 126), it('11', 306, 126), it('2', 478, 126),
  it('3', 564, 126), it('DEMO Bravo', 589, 126, 60), it('BBB', 697, 126)
])];

// B. Match identity, session time and officials on three separate rows.
const tieAboveTimeAboveOfficials = [page(1, [
  it('Start Time', 115, 96), it('End Time', 154, 96), it('Table 1', 200, 96), it('Table 2', 250, 96),
  it('AAA-BBB', 197, 108), it('CCC-DDD', 249, 108),
  it('10:00', 123, 113), it('12:00', 160, 113),
  it('28,4,10', 200, 119), it('24,3,1', 252, 119)
])];

// C. Two independent grids side by side — two days on one sheet.
const sideBySidePanels = [page(1, [
  it('Start', 124, 105), it('End', 183, 105), it('Table 1', 250, 105), it('Re.', 349, 105),
  it('Start', 524, 105), it('End', 583, 105), it('Table 1', 650, 105), it('Re.', 752, 105),
  it('12:00', 119, 189), it('12:45', 176, 189), it('AAA-BBB', 239, 189),
  it('12:00', 519, 189), it('12:45', 576, 189), it('CCC-DDD', 640, 189),
  it('10,9', 257, 207), it('11,20', 654, 207)
], 842, 595)];

// D. A grid followed by a roster page that repeats no header.
const gridThenRosterPage = [
  numericGridRosterRight[0],
  page(2, [
    it('ID', 76, 75), it('FULL-NAME', 117, 75), it('ASS', 329, 75),
    it('1', 79, 94), it('DEMO Alpha', 117, 94, 80), it('AAA', 328, 94),
    it('2', 79, 114), it('DEMO Bravo', 117, 114, 80), it('BBB', 328, 114),
    it('3', 79, 134), it('DEMO Charlie', 117, 134, 80), it('CCC', 328, 134)
  ])
];

// E. Roster carrying gender, status and a group letter; schedule names groups.
const letteredGroupsRoster = [page(1, [
  it('NO', 121, 106), it('Name', 157, 106), it('Asso', 317, 106), it('Gender', 376, 106), it('Status', 426, 106), it('Group', 477, 106),
  it('1', 121, 120), it('DEMO Alpha', 157, 120, 80), it('AAA', 317, 120), it('M', 376, 120), it('BBP', 426, 120), it('J', 477, 120),
  it('2', 121, 134), it('DEMO Bravo', 157, 134, 80), it('BBB', 317, 134), it('F', 376, 134), it('BB', 426, 134), it('J', 477, 134),
  it('3', 121, 148), it('DEMO Charlie', 157, 148, 80), it('CCC', 317, 148), it('F', 376, 148), it('WB', 426, 148), it('K', 477, 148),
  it('4', 121, 162), it('DEMO Delta', 157, 162, 80), it('DDD', 317, 162), it('M', 376, 162), it('NU', 426, 162), it('K', 477, 162)
])];

const letteredGroupsSchedule = [page(1, [
  it('Start time', 69, 120), it('Table 1', 128, 120), it('Table 2', 179, 120),
  it('10:00', 78, 138), it('MT G1', 131, 138), it('MT G2', 182, 138),
  it('J', 141, 156), it('K', 192, 156)
])];

// F. Names written into the cells, assistant printed under the umpire.
const namesInCells = [page(1, [
  it('T 1', 180, 118), it('RES', 304, 118), it('N', 393, 118), it('Names', 445, 118), it('ASS', 523, 118),
  it('11:00', 49, 143),
  it('DEMO Echo', 130, 151, 70),
  it('DEMO Foxtrot', 143, 173, 70),
  it('1', 393, 184), it('DEMO Echo', 424, 184, 70), it('AAA', 525, 184),
  it('2', 393, 196), it('DEMO Foxtrot', 424, 196, 70), it('BBB', 525, 196),
  it('DEMO Golf', 130, 240, 70),
  it('DEMO Hotel', 143, 262, 70)
])];

// G. The same duty written with each separator in use; order carries the roles.
const separatorVariants = [page(1, [
  it('Start', 169, 100), it('T1', 220, 100), it('T2', 263, 100), it('T3', 305, 100), it('T4', 348, 100),
  it('10:30', 167, 112), it('8,7', 219, 112), it('8+7', 263, 112), it('8-7', 305, 112), it('8/7', 348, 112),
  it('11:05', 167, 126), it('28,4,10', 219, 126)
])];

// I. A reserve column printed a line above the table headings, as two issuers
// do, next to a team tie that gives a table its own rotating reserve.
const reserveShiftAndTableReserve = [page(1, [
  it('R Hall 1', 491, 97),
  it('Start time', 59, 104), it('Table 1', 103, 104), it('Table 2', 142, 104),
  it('AAA-BBB', 101, 118), it('CCC-DDD', 140, 118),
  it('10:00', 65, 124),
  it('28,4,10', 103, 132), it('24,3', 142, 132), it('11,33', 489, 132)
])];

// J. One official per row, the role printed in its own column, the time and
// table printed once per match on the first of its rows. Carries a printed
// blank row and, deliberately, one table booked twice at one time — both of
// which the corpus document for this family also has.
const rowPerOfficial = [page(1, [
  it('Umpire Schedule 19.12.2026', 200, 67, 140),
  it('Time', 52, 107), it('Table', 102, 107), it('ID', 149, 107),
  it('U', 181, 107, 8), it('Umpire', 200, 107), it('Ass.', 373, 107), it('Match', 492, 107),
  it('AU', 178, 120, 12),

  it('19:00', 59, 134), it('1', 112, 134, 6), it('13', 148, 134, 10), it('U', 181, 134, 8),
  it('ALVES Mariana', 200, 134, 70), it('BRA', 373, 134), it('UZB', 496, 134),
  it('29', 148, 148, 10), it('AU', 178, 148, 12),
  it('KOWALSKI Piotr', 200, 148, 74), it('POL', 373, 148), it('KAZ', 496, 148),

  it('19:00', 59, 162), it('2', 112, 162, 6), it('15', 148, 162, 10), it('U', 181, 162, 8),
  it('NAKAMURA Rei', 200, 162, 72), it('JPN', 373, 162), it('QAT', 496, 162),
  it('30', 148, 176, 10), it('AU', 178, 176, 12),
  it('SILVA Tomas', 200, 176, 62), it('POR', 373, 176), it('QAT', 496, 176),

  it('x', 69, 190, 5), it('x', 112, 190, 5), it('o', 150, 190, 5), it('U', 181, 190, 8),
  it('.', 200, 190, 4), it('.', 373, 190, 4),
  it('o', 150, 203, 5), it('AU', 178, 203, 12), it('.', 200, 203, 4), it('.', 373, 203, 4),

  it('19:30', 59, 217), it('1', 112, 217, 6), it('24', 148, 217, 10), it('U', 181, 217, 8),
  it('HAIDARI Noor', 200, 217, 68), it('AFG', 373, 217), it('IND', 496, 217),
  it('16', 148, 231, 10), it('AU', 178, 231, 12),
  it('OKAFOR Chidi', 200, 231, 66), it('NGR', 373, 231), it('JPN', 496, 231),

  it('19:30', 59, 245), it('1', 112, 245, 6), it('18', 148, 245, 10), it('U', 181, 245, 8),
  it('BERG Annika', 200, 245, 64), it('SWE', 373, 245), it('TPE', 496, 245),
  it('32', 148, 259, 10), it('AU', 178, 259, 12),
  it('MOREAU Luc', 200, 259, 62), it('FRA', 373, 259), it('KOR', 495, 259)
], 595, 842)];

module.exports = {
  reserveShiftAndTableReserve,
  rowPerOfficial,
  separatorVariants,
  numericGridRosterRight,
  tieAboveTimeAboveOfficials,
  sideBySidePanels,
  gridThenRosterPage,
  letteredGroupsRoster,
  letteredGroupsSchedule,
  namesInCells
};
