const {
  MIN_QUOTES,
  firstPublicName,
  pickNeighborQuotes,
  buildNeighborQuotesPayload,
  applyDemoNeighborQuotes,
  societyCityWhere,
} = require("../lib/neighborQuotes");

function assert(condition, message) {
  if (!condition) throw new Error(message);
}

function review(overrides = {}) {
  return {
    id: overrides.id || "r1",
    reviewerId: overrides.reviewerId || "u1",
    rating: overrides.rating == null ? 5 : overrides.rating,
    comment: overrides.comment == null ? "Tastes like home." : overrides.comment,
    hidden: overrides.hidden || false,
    createdAt: overrides.createdAt || "2026-12-10T10:00:00.000Z",
    reviewer: {
      name: overrides.name == null ? "Ananya Sharma" : overrides.name,
      society: {
        name: overrides.societyName || "Prestige Notting Hill",
        city: overrides.city || "Bengaluru",
      },
    },
  };
}

function main() {
  assert(firstPublicName("Ananya Sharma") === "Ananya", "first name only");
  assert(firstPublicName("") === "Neighbor", "missing name");
  assert(firstPublicName("+919845154070") === "Neighbor", "phone is not a name");

  const one = pickNeighborQuotes([review({ id: "a", reviewerId: "1" })]);
  assert(one.length === 1, "a single eligible comment is enough to show");
  assert(one[0].name === "Ananya", "first name on the card");

  const three = pickNeighborQuotes([
    review({ id: "a", reviewerId: "1", createdAt: "2026-12-10T12:00:00.000Z" }),
    review({ id: "b", reviewerId: "2", name: "Rahul", createdAt: "2026-12-09T12:00:00.000Z" }),
    review({ id: "c", reviewerId: "3", name: "Meera", createdAt: "2026-12-08T12:00:00.000Z" }),
    review({
      id: "d",
      reviewerId: "1",
      comment: "Older from Ananya",
      createdAt: "2026-12-01T12:00:00.000Z",
    }),
  ]);
  assert(three.length === 3, "three unique reviewers are enough");
  assert(three[0].name === "Ananya", "newest unique reviewer first");
  assert(three.every((row) => !("listingName" in row)), "dish name stays off the card");
  assert(three.every((row) => !("reviewerId" in row)), "reviewer id stays off the public card");

  const skipped = pickNeighborQuotes([
    review({ id: "a", reviewerId: "1", rating: 3 }),
    review({ id: "b", reviewerId: "2", comment: "   " }),
    review({ id: "c", reviewerId: "3", hidden: true }),
    review({ id: "d", reviewerId: "4", name: "Kavya" }),
    review({ id: "e", reviewerId: "5", name: "Rohit" }),
  ]);
  assert(skipped.length === 2, "low stars, blank comments, and hidden rows do not count");

  const payload = buildNeighborQuotesPayload(
    [
      review({ id: "a", reviewerId: "1", rating: 5 }),
      review({ id: "b", reviewerId: "2", name: "Rahul", rating: 4 }),
      review({ id: "c", reviewerId: "3", name: "Meera", rating: 5 }),
      review({ id: "d", reviewerId: "4", name: "Kavya", rating: 2, comment: "Cold" }),
    ],
    { cityKey: "bengaluru" }
  );
  assert(payload.visible === true, "strip is visible with three quotes");
  assert(payload.cityLabel === "Bengaluru", "canonical city label");
  assert(payload.reviewCount === 4, "aggregates include low-star reviews");
  assert(payload.quotedCount === 3, "quoted count is 4-5 star comments");
  assert(payload.ratingAverage === 4, "average is one decimal from all visible reviews");
  assert(payload.quotes[0].societyName === "Prestige Notting Hill", "society on the card");
  assert(MIN_QUOTES === 1, "one eligible comment is enough");

  const demo = applyDemoNeighborQuotes(
    buildNeighborQuotesPayload([review()], { cityKey: "bengaluru" }),
    true
  );
  assert(demo.quotes.length >= 4, "demo quotes fill the strip");
  assert(
    demo.quotes.some((row) => row.id === "demo-rahul"),
    "demo cards are included"
  );
  const noDemo = applyDemoNeighborQuotes(
    buildNeighborQuotesPayload([review()], { cityKey: "bengaluru" }),
    false
  );
  assert(noDemo.quotes.length === 1, "production does not pad demo quotes");

  const cityWhere = societyCityWhere("bengaluru");
  assert(cityWhere && Array.isArray(cityWhere.OR), "city filter uses OR equals");
  assert(
    cityWhere.OR.some((row) => row.city.equals === "Bengaluru"),
    "city filter includes the display name"
  );

  console.log("neighbor-quotes tests passed");
}

main();
