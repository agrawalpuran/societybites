const {
  canonicalCityKey,
  CITY_ALIASES,
  listKnownCities,
} = require("./launchCity");

const MIN_QUOTES = 1;
const QUOTE_LIMIT = 12;

function cityLabelForKey(cityKey) {
  const known = listKnownCities().find((city) => city.cityKey === cityKey);
  return (known && known.displayName) || cityKey || "";
}

const DEMO_QUOTES = [
  {
    id: "demo-ananya",
    rating: 5,
    comment: "Tastes like home. Ready on time.",
    name: "Ananya",
    societyName: "Prestige Notting Hill",
  },
  {
    id: "demo-rahul",
    rating: 4,
    comment: "Fresh, packing was neat.",
    name: "Rahul",
    societyName: "Brigade Gateway",
  },
  {
    id: "demo-meera",
    rating: 5,
    comment: "Kids asked for seconds.",
    name: "Meera",
    societyName: "Sobha Dream Acres",
  },
  {
    id: "demo-kavya",
    rating: 5,
    comment: "Hot, on time, would order again.",
    name: "Kavya",
    societyName: "Prestige Notting Hill",
  },
];

function shouldUseDemoQuotes() {
  const flag = String(process.env.DEMO_NEIGHBOR_QUOTES || "").toLowerCase();
  if (flag === "false" || flag === "0") return false;
  if (flag === "true" || flag === "1") return true;
  return process.env.NODE_ENV !== "production";
}

function applyDemoNeighborQuotes(payload, enabled = shouldUseDemoQuotes()) {
  if (!enabled || !payload) return payload;
  const comments = new Set((payload.quotes || []).map((row) => row.comment));
  const extras = DEMO_QUOTES.filter((row) => !comments.has(row.comment));
  const quotes = [...(payload.quotes || []), ...extras].slice(0, QUOTE_LIMIT);
  if (quotes.length === 0) return payload;
  return {
    ...payload,
    visible: true,
    ratingAverage: payload.ratingAverage || 4.8,
    reviewCount: Math.max(payload.reviewCount || 0, quotes.length),
    quotedCount: Math.max(payload.quotedCount || 0, quotes.length),
    quotes,
  };
}

function emptyPayload(cityKey) {
  return {
    visible: false,
    cityKey: cityKey || "",
    cityLabel: cityLabelForKey(cityKey),
    ratingAverage: null,
    reviewCount: 0,
    quotedCount: 0,
    quotes: [],
  };
}

function firstPublicName(name) {
  const raw = String(name || "").trim();
  if (!raw) return "Neighbor";
  if (/^\+?\d[\d\s-]{6,}$/.test(raw)) return "Neighbor";
  const first = raw.split(/\s+/)[0];
  return first || "Neighbor";
}

function commentText(review) {
  return String((review && review.comment) || "").trim();
}

function isEligibleQuote(review) {
  if (!review || review.hidden) return false;
  const rating = Number(review.rating);
  if (!Number.isFinite(rating) || rating < 4) return false;
  return commentText(review).length > 0;
}

function serializeQuote(review) {
  const reviewer = (review && review.reviewer) || {};
  const society = reviewer.society || {};
  return {
    id: review.id,
    rating: Number(review.rating),
    comment: commentText(review),
    name: firstPublicName(reviewer.name),
    societyName: String(society.name || "").trim(),
  };
}

function pickNeighborQuotes(reviews, options = {}) {
  const minQuotes = options.minQuotes == null ? MIN_QUOTES : options.minQuotes;
  const limit = options.limit == null ? QUOTE_LIMIT : options.limit;
  const eligible = (reviews || [])
    .filter(isEligibleQuote)
    .slice()
    .sort((a, b) => {
      const ta = new Date(a.createdAt).getTime() || 0;
      const tb = new Date(b.createdAt).getTime() || 0;
      return tb - ta;
    });

  const seen = new Set();
  const unique = [];
  for (const review of eligible) {
    const key = String(review.reviewerId || review.id);
    if (seen.has(key)) continue;
    seen.add(key);
    unique.push(review);
    if (unique.length >= limit) break;
  }

  if (unique.length < minQuotes) return [];
  return unique.map(serializeQuote);
}

function roundAverage(sum, count) {
  if (!count) return null;
  return Math.round((sum / count) * 10) / 10;
}

function buildNeighborQuotesPayload(reviews, options = {}) {
  const cityKey = options.cityKey || "";
  const hiddenOut = (reviews || []).filter((review) => review && !review.hidden);
  if (hiddenOut.length === 0) {
    return emptyPayload(cityKey);
  }

  let sum = 0;
  let quotedCount = 0;
  for (const review of hiddenOut) {
    const rating = Number(review.rating);
    if (Number.isFinite(rating)) sum += rating;
    if (isEligibleQuote(review)) quotedCount += 1;
  }

  const quotes = pickNeighborQuotes(hiddenOut, options);
  return {
    visible: quotes.length >= MIN_QUOTES,
    cityKey,
    cityLabel: options.cityLabel || cityLabelForKey(cityKey),
    ratingAverage: roundAverage(sum, hiddenOut.length),
    reviewCount: hiddenOut.length,
    quotedCount,
    quotes: quotes.length >= MIN_QUOTES ? quotes : [],
  };
}

function societyCityWhere(cityKey) {
  const labels = new Set();
  for (const alias of CITY_ALIASES[cityKey] || []) labels.add(alias);
  const known = listKnownCities().find((city) => city.cityKey === cityKey);
  if (known && known.displayName) labels.add(known.displayName);
  if (cityKey) labels.add(cityKey);
  const values = [...labels].filter(Boolean);
  if (values.length === 0) return null;
  return {
    OR: values.map((city) => ({
      city: { equals: city, mode: "insensitive" },
    })),
  };
}

async function resolveNeighborCityKey(prisma, options = {}) {
  const user = options.user;
  if (user && user.societyId) {
    const society = await prisma.society.findUnique({
      where: { id: user.societyId },
      select: { city: true },
    });
    const fromSociety = canonicalCityKey(society && society.city);
    if (fromSociety) return fromSociety;
  }
  const fromQuery = canonicalCityKey(options.cityKey || options.city);
  if (fromQuery) return fromQuery;
  return "";
}

async function loadNeighborQuotes(prisma, options = {}) {
  const cityKey = await resolveNeighborCityKey(prisma, options);
  if (!cityKey) {
    return applyDemoNeighborQuotes(emptyPayload(""));
  }

  const cityWhere = societyCityWhere(cityKey);
  if (!cityWhere) {
    return applyDemoNeighborQuotes(emptyPayload(cityKey));
  }

  const reviews = await prisma.review.findMany({
    where: {
      hidden: false,
      reviewer: { society: cityWhere },
    },
    select: {
      id: true,
      rating: true,
      comment: true,
      hidden: true,
      createdAt: true,
      reviewerId: true,
      reviewer: {
        select: {
          name: true,
          society: { select: { name: true, city: true } },
        },
      },
    },
    orderBy: { createdAt: "desc" },
    take: 80,
  });

  return applyDemoNeighborQuotes(
    buildNeighborQuotesPayload(reviews, { cityKey })
  );
}

module.exports = {
  MIN_QUOTES,
  QUOTE_LIMIT,
  firstPublicName,
  pickNeighborQuotes,
  buildNeighborQuotesPayload,
  resolveNeighborCityKey,
  loadNeighborQuotes,
  emptyPayload,
  applyDemoNeighborQuotes,
  shouldUseDemoQuotes,
  DEMO_QUOTES,
  societyCityWhere,
};
