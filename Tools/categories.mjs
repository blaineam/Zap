// Shared category definitions for the Zap content pipeline.
// `id` is the stable key used in packs, the manifest, and Match.categoryID.
// `opentdb` maps the category to its OpenTDB numeric id for seeding.
export const CATEGORIES = [
  { id: "general",       title: "General Knowledge", symbol: "lightbulb.fill",       accentHex: "FFD400", opentdb: 9  },
  { id: "science",       title: "Science & Nature",  symbol: "atom",                 accentHex: "1FB6FF", opentdb: 17 },
  { id: "history",       title: "History",           symbol: "scroll.fill",          accentHex: "C97A40", opentdb: 23 },
  { id: "geography",     title: "Geography",         symbol: "globe.americas.fill",  accentHex: "34C759", opentdb: 22 },
  { id: "entertainment", title: "Film & TV",         symbol: "film.fill",            accentHex: "FF375F", opentdb: 11 },
  { id: "television",    title: "Television",        symbol: "tv.fill",              accentHex: "FF6482", opentdb: 14 },
  { id: "music",         title: "Music",             symbol: "music.note",           accentHex: "BF5AF2", opentdb: 12 },
  { id: "sports",        title: "Sports",            symbol: "sportscourt.fill",     accentHex: "FF9F0A", opentdb: 21 },
  { id: "football",      title: "American Football", symbol: "american.football.fill", accentHex: "8B5A2B", opentdb: null, curated: true },
  { id: "soccer",        title: "Soccer",            symbol: "soccerball",           accentHex: "00A550", opentdb: null, curated: true },
  { id: "baseball",      title: "Baseball",          symbol: "baseball.fill",        accentHex: "C41E3A", opentdb: null, curated: true },
  { id: "basketball",    title: "Basketball",        symbol: "basketball.fill",      accentHex: "F27C22", opentdb: null, curated: true },
  { id: "hockey",        title: "Hockey",            symbol: "hockey.puck.fill",     accentHex: "00539C", opentdb: null, curated: true },
  { id: "olympics",      title: "Olympics",          symbol: "medal.fill",           accentHex: "D4AC0D", opentdb: null, curated: true },
  { id: "videogames",    title: "Video Games",       symbol: "gamecontroller.fill",  accentHex: "5E5CE6", opentdb: 15 },
  { id: "boardgames",    title: "Board Games",       symbol: "dice.fill",            accentHex: "AF52DE", opentdb: 16 },
  { id: "books",         title: "Books",             symbol: "books.vertical.fill",  accentHex: "A2845E", opentdb: 10 },
  { id: "computers",     title: "Computers",         symbol: "desktopcomputer",      accentHex: "64D2FF", opentdb: 18 },
  { id: "math",          title: "Mathematics",       symbol: "function",             accentHex: "30D158", opentdb: 19 },
  { id: "mythology",     title: "Mythology",         symbol: "bolt.heart.fill",      accentHex: "FFD60A", opentdb: 20 },
  { id: "animals",       title: "Animals",           symbol: "pawprint.fill",        accentHex: "32ADE6", opentdb: 27 },
  { id: "vehicles",      title: "Vehicles",          symbol: "car.fill",             accentHex: "FF453A", opentdb: 28 },
  { id: "celebrities",   title: "Celebrities",       symbol: "star.fill",            accentHex: "FF2D55", opentdb: 26 },
  { id: "anime",         title: "Anime & Manga",     symbol: "sparkles",             accentHex: "FF7AB2", opentdb: 31 },
  { id: "cartoons",      title: "Cartoons",          symbol: "theatermasks.fill",    accentHex: "FFB340", opentdb: 32 },
  { id: "comics",        title: "Comics",            symbol: "bubble.left.fill",     accentHex: "5AC8FA", opentdb: 29 },
  // Curated (not from OpenTDB) — hand-authored, KJV-based. opentdb: null so the
  // OpenTDB fetch/mirror tooling skips it.
  { id: "bible",         title: "Bible",             symbol: "book.closed.fill",     accentHex: "C9A227", opentdb: null, curated: true },
];

export function categoryById(id) {
  return CATEGORIES.find((c) => c.id === id);
}
