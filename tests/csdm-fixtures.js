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

// K. Playing tables headed by the bare number, duty columns whose headings are
// printed as two words, the match printed above the session as a run of words
// wider than its own column, the officials a row below the time, and a roster
// printed under the grid whose second column of reference numbers falls inside
// a resource column.
const numberedColumnsWithMatchups = [page(1, [
  it('Umpire', 365, 111, 36), it('Schedule', 417, 111, 44),
  it('DAY', 32, 131, 22), it('4', 54, 131, 5),

  it('Time', 36, 146, 19), it('1', 150, 146, 4), it('2', 347, 146, 4), it('3', 543, 146, 4),
  it('FoP', 654, 146, 15), it('Rev.', 671, 146, 17), it('CA', 721, 146, 12),
  it('Racket', 750, 146, 26), it('Control', 778, 146, 28),

  it('ALVARES', 69, 161, 31), it('Rui', 101, 161, 12), it('-', 110, 161, 4), it('Ana', 113, 161, 11),
  it('POR', 125, 161, 18), it('vs', 143, 161, 8), it('NDIAYE', 154, 161, 28), it('Awa', 182, 161, 18),
  it('Sow', 203, 161, 16), it('SEN', 221, 161, 18),
  it('BERG', 284, 161, 22), it('Ida', 309, 161, 9), it('SWE', 318, 161, 18), it('vs', 338, 161, 8),
  it('MORENO', 348, 161, 33), it('Lucia', 383, 161, 18), it('ESP', 402, 161, 18),
  it('OKONKWO', 470, 161, 38), it('Chidi', 489, 161, 20), it('NGR', 515, 161, 18), it('vs', 533, 161, 8),
  it('HAN', 543, 161, 18), it('Soo', 563, 161, 16), it('-', 583, 161, 4), it('Jin', 585, 161, 11),
  it('KOR', 607, 161, 18),

  it('11:00', 35, 168, 25), it('9', 669, 168, 5), it('7,10,18', 713, 168, 30), it('17,20', 768, 168, 24),
  it('16,13', 143, 175, 24), it('2,5', 345, 175, 16), it('12,14', 536, 175, 24),

  it('No.', 39, 339, 14), it('Name', 142, 339, 24), it('ASSO', 339, 339, 26),
  it('No.', 539, 339, 14), it('Name', 660, 339, 24), it('Asso', 717, 339, 22),
  it('1', 42, 353, 5), it('DEMO', 118, 353, 26), it('Alpha', 136, 353, 24), it('AAA', 341, 353, 20),
  it('41', 540, 353, 10), it('DEMO', 646, 353, 26), it('Kilo', 671, 353, 18), it('KKK', 718, 353, 20),
  it('2', 42, 366, 5), it('DEMO', 113, 366, 26), it('Bravo', 164, 366, 24), it('BBB', 343, 366, 20),
  it('42', 542, 366, 10), it('DEMO', 643, 366, 26), it('Lima', 668, 366, 18), it('LLL', 718, 366, 20)
], 841.7, 595.4)];


// K. Start and end time in the gutter, the roster printed below the grid, and
// a "Reserve Umpires" list for the day beside its first line (a real layout:
// the list was once read as a second crew on the last table at the last time).
const rosterBelowWithDayReserves = [page(1, [
  it('Start Time', 73, 40), it('End Time', 108, 40), it('Table 1', 149, 40), it('Table 2', 191, 40),
  it('AAA-BBB', 147, 50), it('CCC-DDD', 188, 50),
  it('10:00', 80, 55), it('12:00', 113, 55),
  it('1,3,5', 148, 60), it('2,4,6', 191, 60),
  it('EEE-FFF', 147, 76), it('GGG-HHH', 188, 76),
  it('18:00', 80, 80), it('20:00', 113, 80),
  it('3,5,1', 148, 86), it('4,6,2', 191, 86),
  it('Umpire Number', 79, 160, 50), it('Name', 171, 160), it('Country', 231, 160), it('Status', 276, 160), it('Reserve Umpires', 323, 160, 50),
  it('1', 103, 171), it('DEMO Alpha', 139, 171, 60), it('AAA', 238, 171), it('BB', 281, 171), it('7,8', 341, 171),
  it('2', 103, 182), it('DEMO Bravo', 139, 182, 60), it('BBB', 238, 182), it('BB', 281, 182)
], 612, 792)];

module.exports = {
  rosterBelowWithDayReserves,
  reserveShiftAndTableReserve,
  rowPerOfficial,
  numberedColumnsWithMatchups,
  separatorVariants,
  numericGridRosterRight,
  tieAboveTimeAboveOfficials,
  sideBySidePanels,
  gridThenRosterPage,
  letteredGroupsRoster,
  letteredGroupsSchedule,
  namesInCells
};
