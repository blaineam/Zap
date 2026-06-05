// Shared category definitions for the Zap content pipeline.
// `id` is the stable key used in packs, the manifest, and Match.categoryID.
// `opentdb` maps the category to its OpenTDB numeric id for seeding.
export const CATEGORIES = [
  { id: "general",       title: "General Knowledge", symbol: "lightbulb.fill",      accentHex: "FFD400", opentdb: 9  },
  { id: "science",       title: "Science & Nature",  symbol: "atom",               accentHex: "1FB6FF", opentdb: 17 },
  { id: "history",       title: "History",           symbol: "scroll.fill",        accentHex: "C97A40", opentdb: 23 },
  { id: "geography",     title: "Geography",         symbol: "globe.americas.fill", accentHex: "34C759", opentdb: 22 },
  { id: "entertainment", title: "Film & TV",         symbol: "film.fill",          accentHex: "FF375F", opentdb: 11 },
  { id: "music",         title: "Music",             symbol: "music.note",         accentHex: "BF5AF2", opentdb: 12 },
  { id: "sports",        title: "Sports",            symbol: "sportscourt.fill",   accentHex: "FF9F0A", opentdb: 21 },
  { id: "videogames",    title: "Video Games",       symbol: "gamecontroller.fill", accentHex: "5E5CE6", opentdb: 15 },
];

export function categoryById(id) {
  return CATEGORIES.find((c) => c.id === id);
}
