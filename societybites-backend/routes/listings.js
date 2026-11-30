const express = require("express");
const prisma = require("../lib/prisma");
const { asyncHandler } = require("../utils/asyncHandler");
const { requireUser, requireJoinedSociety } = require("../middleware/requireUser");
const {
  attachQuantitySold,
  attachListingReviewAggregates,
} = require("../utils/listingSerializer");
const { serializeListingsWithSellerOrderability } = require("../lib/listingOrderability");
const {
  toggleListingLike,
  listListingLikers,
} = require("../lib/listingLikes");
const {
  parseFoodType,
  assertFoodTypeTagCompatibility,
} = require("../utils/foodType");
const {
  expireDueListings,
  expireListingIfDue,
  isPastAvailableAt,
  DISCOVERABLE_STATUSES,
} = require("../utils/listingExpiry");
const { campaignHasOrders } = require("../lib/preorder");
const {
  discoverNearbySellers,
  getNearbySellerStorefront,
} = require("../lib/nearbyDiscovery");
const {
  discoverGuestKitchens,
  getGuestKitchenStorefront,
} = require("../lib/guestDiscovery");
const {
  previewPartnerDeliveryForListing,
} = require("../lib/delivery/deliveryService");
const {
  parseListingCategories,
  categoryWriteFields,
  categoryQueryFilter,
} = require("../utils/listingCategories");
const {
  parseCatalogType,
  catalogListWhere,
  isRegularMarketplaceListing,
  listingInActiveCampaign,
  ACTIVE_CAMPAIGN_MOVE_ERROR,
  ACTIVE_CAMPAIGN_DELETE_ERROR,
} = require("../lib/listingCatalog");
const {
  availabilityWriteFields,
  availabilityUpdateFields,
  attachMadeToOrderCapacity,
  resolveListingQuantity,
} = require("../lib/listingAvailability");
const {
  recurringWriteFields,
  recurringUpdateFields,
  attachRecurringAvailability,
} = require("../lib/recurringAvailability");
const { withoutAutomatedTestListings } = require("../lib/testListingNames");
const {
  sortSellerCatalogListings,
  allocateFrontDisplayOrders,
  applySellerCatalogOrder,
} = require("../lib/listingCatalogOrder");
const {
  parseVariantCreatePayload,
  newVariantGroupId,
  sortVariantSiblings,
} = require("../lib/listingVariants");
const {
  resolveCreateListingStatus,
  draftIdsToPublish,
} = require("../lib/listingPublish");
const { authorizeListingForBuyer } = require("../lib/crossSocietyOrder");
const {
  parseDiscountCreateFields,
  parseDiscountUpdateFields,
} = require("../lib/listingDiscount");

async function jsonListings(listings, viewerUserId) {
  const withCapacity = await attachMadeToOrderCapacity(prisma, listings);
  const withRecurring = await attachRecurringAvailability(prisma, withCapacity);
  await Promise.all([
    attachQuantitySold(prisma, withRecurring),
    attachListingReviewAggregates(prisma, withRecurring),
  ]);
  return serializeListingsWithSellerOrderability(withRecurring, { viewerUserId });
}

async function jsonListing(listing, viewerUserId) {
  const [serialized] = await jsonListings([listing], viewerUserId);
  return serialized;
}

/** Same visibility as buyer Home / checkout (in-society or eligible cross-society). */
async function buyerCanViewListing(req, listing) {
  if (!listing) return false;
  if (listing.sellerId === req.user.id) return true;
  if (!req.user.societyId) return false;
  if (listing.societyId === req.user.societyId) return true;
  try {
    await authorizeListingForBuyer({
      buyer: req.user,
      listing,
      clientRadiusKm:
        req.query.radiusKm != null ? Number(req.query.radiusKm) : undefined,
      clientDistanceKm:
        req.query.distanceKm != null ? Number(req.query.distanceKm) : undefined,
    });
    return true;
  } catch {
    return false;
  }
}

const listingInclude = {
  seller: {
    include: { flat: true },
  },
};

async function rejectCommittedCampaignProductMutation(listing, res) {
  if (!listing.campaignId || !(await campaignHasOrders(listing.campaignId))) {
    return false;
  }
  res.status(400).json({
    error: "This product cannot be changed because orders have already been placed.",
  });
  return true;
}

const router = express.Router();

const PLAN_CARRIER_ID =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

router.use((req, res, next) => {
  if (!["POST", "PUT", "PATCH", "DELETE"].includes(req.method)) return next();
  const segment = String(req.path || "").split("/").filter(Boolean)[0] || "";
  if (!PLAN_CARRIER_ID.test(segment)) return next();
  return requireUser(req, res, () => {
    prisma.listing
      .findUnique({
        where: { id: segment },
        select: { catalogType: true },
      })
      .then((listing) => {
        if (res.headersSent) return;
        if (listing && listing.catalogType === "PLAN") {
          res.status(400).json({
            error: "Edit meal plans from Meal plans.",
            code: "PLAN_CARRIER",
          });
          return;
        }
        next();
      })
      .catch(next);
  });
});

router.get(
  "/guest-kitchens",
  asyncHandler(async (req, res) => {
    const payload = await discoverGuestKitchens({ query: req.query });
    res.json(payload);
  })
);

router.get(
  "/guest-kitchens/:sellerId",
  asyncHandler(async (req, res) => {
    const payload = await getGuestKitchenStorefront({
      sellerId: req.params.sellerId,
      query: req.query,
    });
    res.json(payload);
  })
);

router.get(
  "/nearby-sellers",
  requireUser,
  asyncHandler(async (req, res) => {
    const societyId = requireJoinedSociety(req, res);
    if (!societyId) return;

    const payload = await discoverNearbySellers({
      buyer: req.user,
      query: req.query,
    });
    res.json(payload);
  })
);

router.get(
  "/nearby-sellers/:sellerId",
  requireUser,
  asyncHandler(async (req, res) => {
    const societyId = requireJoinedSociety(req, res);
    if (!societyId) return;

    const payload = await getNearbySellerStorefront({
      buyer: req.user,
      sellerId: req.params.sellerId,
      query: req.query,
    });
    res.json(payload);
  })
);

router.get(
  "/",
  requireUser,
  asyncHandler(async (req, res) => {
    const societyId = requireJoinedSociety(req, res);
    if (!societyId) return;

    const { sellerId, status = "active", search, category, catalogType } = req.query;

    const searchTerm = search ? String(search).trim() : "";
    const sellerScope = sellerId ? String(sellerId) : null;
    const isDiscoverableBuyerFeed = status === "discoverable" && !sellerScope;

    let statusFilter;
    if (status === "all") {
      // Seller management view: exclude soft-deleted (inactive) only
      statusFilter = {
        status: { in: ["draft", "active", "paused", "sold_out", "expired"] },
      };
    } else if (status === "discoverable") {
      // Buyer marketplace: currently orderable plus expired (visible, not orderable)
      statusFilter = { status: { in: DISCOVERABLE_STATUSES } };
    } else if (status) {
      statusFilter = { status: String(status) };
    } else {
      statusFilter = { status: "active" };
    }

    let catalogWhere;
    try {
      catalogWhere = catalogListWhere({
        catalogType,
        sellerId,
        userId: req.user.id,
      });
    } catch (err) {
      return res.status(err.statusCode || 400).json({ error: err.message });
    }

    const extraFilters = [];
    const categoryFilter = categoryQueryFilter(category);
    if (Object.keys(categoryFilter).length > 0) extraFilters.push(categoryFilter);
    if (searchTerm) {
      extraFilters.push({
        OR: [
          { name: { contains: searchTerm, mode: "insensitive" } },
          { description: { contains: searchTerm, mode: "insensitive" } },
        ],
      });
    }

    if (!isDiscoverableBuyerFeed) {
      await expireDueListings(
        prisma,
        sellerScope ? { sellerId: sellerScope } : { societyId }
      );
    }

    let listings = await prisma.listing.findMany({
      where: {
        societyId,
        ...catalogWhere,
        ...(sellerScope && { sellerId: sellerScope }),
        ...statusFilter,
        ...(extraFilters.length === 1 ? extraFilters[0] : {}),
        ...(extraFilters.length > 1 ? { AND: extraFilters } : {}),
      },
      include: listingInclude,
      orderBy: { createdAt: "desc" },
    });

    if (sellerScope) {
      listings = sortSellerCatalogListings(listings);
    }

    if (isDiscoverableBuyerFeed) {
      const dueIds = listings
        .filter((listing) => isPastAvailableAt(listing))
        .map((listing) => listing.id);
      if (dueIds.length > 0) {
        await expireDueListings(prisma, { ids: dueIds });
        for (const listing of listings) {
          if (dueIds.includes(listing.id)) {
            listing.status = "expired";
          }
        }
      }
    }

    const buyerVisible = isDiscoverableBuyerFeed
      ? withoutAutomatedTestListings(listings)
      : listings;
    const payload = await jsonListings(buyerVisible, req.user.id);
    res.json(payload);
  })
);

router.post(
  "/:id/like",
  requireUser,
  asyncHandler(async (req, res) => {
    const listing = await prisma.listing.findUnique({
      where: { id: req.params.id },
      select: { id: true, variantGroupId: true, sellerId: true },
    });
    if (!listing) {
      return res.status(404).json({ error: "Listing not found" });
    }
    const result = await toggleListingLike(prisma, {
      userId: req.user.id,
      listing,
    });
    res.json(result);
  })
);

router.get(
  "/:id/likes",
  requireUser,
  asyncHandler(async (req, res) => {
    const listing = await prisma.listing.findUnique({
      where: { id: req.params.id },
      select: { id: true, variantGroupId: true, sellerId: true },
    });
    if (!listing || listing.sellerId !== req.user.id) {
      return res.status(404).json({ error: "Listing not found" });
    }
    const likes = await listListingLikers(prisma, listing);
    res.json({ likes });
  })
);

router.get(
  "/:id/variants",
  requireUser,
  asyncHandler(async (req, res) => {
    const societyId = requireJoinedSociety(req, res);
    if (!societyId) return;

    const listing = await prisma.listing.findUnique({
      where: { id: req.params.id },
      select: {
        id: true,
        societyId: true,
        sellerId: true,
        variantGroupId: true,
        catalogType: true,
        campaignId: true,
        status: true,
      },
    });

    if (!listing || !(await buyerCanViewListing(req, listing))) {
      return res.status(404).json({ error: "Listing not found" });
    }

    const isOwner = listing.sellerId === req.user.id;
    if (!isRegularMarketplaceListing(listing) && !isOwner) {
      return res.status(404).json({ error: "Listing not found" });
    }

    if (!listing.variantGroupId) {
      const full = await prisma.listing.findUnique({
        where: { id: listing.id },
        include: listingInclude,
      });
      return res.json(await jsonListings([full], req.user.id));
    }

    const siblings = await prisma.listing.findMany({
      where: {
        variantGroupId: listing.variantGroupId,
        sellerId: listing.sellerId,
        ...(isOwner ? {} : { status: { in: DISCOVERABLE_STATUSES } }),
      },
      include: listingInclude,
    });
    res.json(await jsonListings(sortVariantSiblings(siblings), req.user.id));
  })
);

router.get(
  "/:id/partner-delivery",
  requireUser,
  asyncHandler(async (req, res) => {
    const societyId = requireJoinedSociety(req, res);
    if (!societyId) return;

    const listing = await prisma.listing.findUnique({
      where: { id: req.params.id },
      select: {
        id: true,
        societyId: true,
        sellerId: true,
        catalogType: true,
        campaignId: true,
        status: true,
      },
    });
    if (!listing || !(await buyerCanViewListing(req, listing))) {
      return res.status(404).json({ error: "Listing not found" });
    }
    const preview = await previewPartnerDeliveryForListing({
      listingId: listing.id,
      buyerId: req.user.id,
      fulfilmentMethod: req.query.fulfilmentMethod,
      paymentMethod: req.query.paymentMethod,
    });
    res.json({ eligible: preview.eligible === true });
  })
);

router.get(
  "/:id",
  requireUser,
  asyncHandler(async (req, res) => {
    const societyId = requireJoinedSociety(req, res);
    if (!societyId) return;

    let listing = await prisma.listing.findUnique({
      where: { id: req.params.id },
      include: listingInclude,
    });

    if (!listing || !(await buyerCanViewListing(req, listing))) {
      return res.status(404).json({ error: "Listing not found" });
    }

    const isOwner = listing.sellerId === req.user.id;
    if (!isRegularMarketplaceListing(listing) && !isOwner) {
      return res.status(404).json({ error: "Listing not found" });
    }
    if (listing.status === "draft" && !isOwner) {
      return res.status(404).json({ error: "Listing not found" });
    }

    listing = await expireListingIfDue(prisma, listing, { include: listingInclude });
    res.json(await jsonListing(listing, req.user.id));
  })
);

router.post(
  "/",
  requireUser,
  asyncHandler(async (req, res) => {
    const {
      name,
      description,
      price,
      quantity = 1,
      availableAt,
      pickupLocation,
      imageUrl,
      weightUnit,
      weightValue,
      tags,
      category,
      foodType,
    } = req.body;

    if (!req.user.societyId) {
      return res.status(400).json({
        error: "You must join a society before creating listings",
      });
    }

    const role = req.user.role || "buyer";
    if (!["seller", "super_admin"].includes(role)) {
      return res.status(403).json({
        error: "Enable selling in Profile before creating listings",
        code: "SELLER_REQUIRED",
      });
    }

    if (!req.user.upiId || !String(req.user.upiId).trim()) {
      return res.status(400).json({
        error: "Add a UPI ID in Profile before creating listings",
        code: "UPI_REQUIRED",
      });
    }

    if (!name || price === undefined) {
      return res.status(400).json({
        error: "name and price are required",
      });
    }

    const parsedFoodType = parseFoodType(foodType, { required: true });
    const listingTags = Array.isArray(tags) ? tags : [];
    assertFoodTypeTagCompatibility(parsedFoodType, listingTags);

    const availableAtDate = availableAt ? new Date(availableAt) : null;
    if (availableAtDate && availableAtDate < new Date()) {
      return res.status(400).json({
        error: "Available Until must be in the future",
      });
    }

    const parsedCatalogType = parseCatalogType(req.body.catalogType);
    let parsedCategories;
    let availabilityFields;
    let recurringFields;
    try {
      parsedCategories = parseListingCategories(req.body, { required: true });
      availabilityFields = availabilityWriteFields({
        catalogType: parsedCatalogType,
        availabilityMode: req.body.availabilityMode,
        preparationTimeMinutes: req.body.preparationTimeMinutes,
        maxDailyOrders: req.body.maxDailyOrders,
      });
      recurringFields = recurringWriteFields(req.body, {
        catalogType: parsedCatalogType,
        availabilityMode: availabilityFields.availabilityMode,
      });
    } catch (err) {
      return res.status(err.statusCode || 400).json({ error: err.message });
    }

    let storedQuantity;
    try {
      storedQuantity = resolveListingQuantity(quantity);
    } catch (err) {
      return res.status(err.statusCode || 400).json({ error: err.message });
    }

    let variantPayload;
    try {
      variantPayload = parseVariantCreatePayload({
        variants: req.body.variants,
        variantInventoryMode: req.body.variantInventoryMode,
        sharedPoolQuantity: req.body.sharedPoolQuantity,
        sharedPoolUnit: req.body.sharedPoolUnit,
      });
    } catch (err) {
      return res.status(err.statusCode || 400).json({ error: err.message });
    }

    const createStatus = resolveCreateListingStatus(req.body);

    let discountFields;
    try {
      discountFields = parseDiscountCreateFields(req.body);
    } catch (err) {
      return res.status(err.statusCode || 400).json({ error: err.message });
    }

    const sharedData = {
      sellerId: req.user.id,
      societyId: req.user.societyId,
      name,
      description,
      availableAt: availableAtDate,
      pickupLocation: pickupLocation || "My Home (Verified)",
      imageUrl,
      tags: listingTags,
      foodType: parsedFoodType,
      status: createStatus,
      ...discountFields,
      ...categoryWriteFields(parsedCategories),
      catalogType: parsedCatalogType,
      ...availabilityFields,
      ...recurringFields,
      ...(recurringFields.recurringEnabled ? { availableAt: null } : {}),
    };

    if (variantPayload) {
      const variantGroupId = newVariantGroupId();
      const created = await prisma.$transaction(async (tx) => {
        const start =
          parsedCatalogType === "REGULAR"
            ? await allocateFrontDisplayOrders(
                tx,
                req.user.id,
                variantPayload.rows.length
              )
            : null;
        return Promise.all(
          variantPayload.rows.map((row, index) =>
            tx.listing.create({
              data: {
                ...sharedData,
                displayOrder: start == null ? null : start + index,
                price: row.price,
                quantity: row.quantity,
                weightUnit: row.weightUnit,
                weightValue: row.weightValue,
                variantGroupId,
                variantLabel: row.variantLabel,
                variantInventoryMode: row.variantInventoryMode,
                portionUnits: row.portionUnits,
              },
              include: listingInclude,
            })
          )
        );
      });
      const primary = sortVariantSiblings(created)[0];
      return res.status(201).json(await jsonListing(primary, req.user.id));
    }

    const listing = await prisma.$transaction(async (tx) => {
      const displayOrder =
        parsedCatalogType === "REGULAR"
          ? await allocateFrontDisplayOrders(tx, req.user.id, 1)
          : null;
      return tx.listing.create({
        data: {
          ...sharedData,
          displayOrder,
          price: parseFloat(price),
          quantity: storedQuantity,
          weightUnit: weightUnit || null,
          weightValue: weightValue || null,
        },
        include: listingInclude,
      });
    });

    res.status(201).json(await jsonListing(listing, req.user.id));
  })
);

router.put(
  "/catalog-order",
  requireUser,
  asyncHandler(async (req, res) => {
    const role = req.user.role || "buyer";
    if (!["seller", "super_admin"].includes(role)) {
      return res.status(403).json({
        error: "Enable selling in Profile before reordering listings",
        code: "SELLER_REQUIRED",
      });
    }

    try {
      const orderedListingIds = await applySellerCatalogOrder(
        prisma,
        req.user.id,
        req.body && req.body.orderedListingIds
      );
      res.json({ success: true, orderedListingIds });
    } catch (err) {
      const statusCode = err.statusCode || 500;
      return res.status(statusCode).json({
        error: statusCode === 500 ? "Internal server error" : err.message,
      });
    }
  })
);

router.patch(
  "/:id/catalog",
  requireUser,
  asyncHandler(async (req, res) => {
    const role = req.user.role || "buyer";
    if (!["seller", "super_admin"].includes(role)) {
      return res.status(403).json({
        error: "Enable selling in Profile before managing listings",
        code: "SELLER_REQUIRED",
      });
    }

    let nextType;
    try {
      nextType = parseCatalogType(req.body && req.body.catalogType, {
        required: true,
      });
    } catch (err) {
      return res.status(err.statusCode || 400).json({ error: err.message });
    }

    const listing = await prisma.listing.findUnique({
      where: { id: req.params.id },
      include: listingInclude,
    });

    if (!listing) {
      return res.status(404).json({ error: "Listing not found" });
    }

    if (listing.sellerId !== req.user.id) {
      return res.status(403).json({ error: "Not allowed to update this listing" });
    }

    if (await listingInActiveCampaign(prisma, listing)) {
      return res.status(400).json({ error: ACTIVE_CAMPAIGN_MOVE_ERROR });
    }

    if ((listing.catalogType || "REGULAR") === nextType) {
      return res.json(await jsonListing(listing, req.user.id));
    }

    const updated = await prisma.listing.update({
      where: { id: listing.id },
      data:
        nextType === "PREORDER"
          ? {
              catalogType: nextType,
              availabilityMode: "READY_NOW",
              preparationTimeMinutes: null,
              maxDailyOrders: null,
              recurringEnabled: false,
              recurringWeekdays: [],
              recurringStartMinute: null,
              recurringEndMinute: null,
              recurringDailyLimit: null,
            }
          : { catalogType: nextType },
      include: listingInclude,
    });

    res.json(await jsonListing(updated, req.user.id));
  })
);

router.patch(
  "/:id",
  requireUser,
  asyncHandler(async (req, res) => {
    let listing = await prisma.listing.findUnique({
      where: { id: req.params.id },
    });

    if (!listing) {
      return res.status(404).json({ error: "Listing not found" });
    }

    if (listing.sellerId !== req.user.id) {
      return res.status(403).json({ error: "Not allowed to update this listing" });
    }

    if (await rejectCommittedCampaignProductMutation(listing, res)) return;

    listing = await expireListingIfDue(prisma, listing);

    const {
      name,
      description,
      price,
      quantity,
      availableAt,
      pickupLocation,
      imageUrl,
      status,
      weightUnit,
      weightValue,
      variantLabel,
      tags,
      category,
      foodType,
    } = req.body;

    const data = {
      ...(name !== undefined && { name }),
      ...(description !== undefined && { description }),
      ...(price !== undefined && { price: parseFloat(price) }),
      ...(pickupLocation !== undefined && { pickupLocation }),
      ...(imageUrl !== undefined && { imageUrl }),
      ...(weightUnit !== undefined && { weightUnit: weightUnit || null }),
      ...(weightValue !== undefined && { weightValue: weightValue || null }),
      ...(variantLabel !== undefined && {
        variantLabel: variantLabel ? String(variantLabel).trim() || null : null,
      }),
      ...(tags !== undefined && { tags: Array.isArray(tags) ? tags : [] }),
      ...(status !== undefined && { status }),
    };

    let parsedCategories;
    try {
      parsedCategories = parseListingCategories(req.body, { required: false });
    } catch (err) {
      return res.status(err.statusCode || 400).json({ error: err.message });
    }
    if (parsedCategories !== undefined) {
      Object.assign(data, categoryWriteFields(parsedCategories));
    }

    try {
      const availabilityFields = availabilityUpdateFields(req.body, listing);
      if (availabilityFields) Object.assign(data, availabilityFields);
      const nextMode = data.availabilityMode || listing.availabilityMode;
      const recurringFields = recurringUpdateFields(req.body, listing, nextMode);
      if (recurringFields) Object.assign(data, recurringFields);
      if (recurringFields && recurringFields.recurringEnabled) {
        data.availableAt = null;
      }
    } catch (err) {
      return res.status(err.statusCode || 400).json({ error: err.message });
    }

    try {
      if (quantity !== undefined) {
        data.quantity = resolveListingQuantity(quantity);
      }
    } catch (err) {
      return res.status(err.statusCode || 400).json({ error: err.message });
    }

    if (foodType !== undefined) {
      data.foodType = parseFoodType(foodType, { required: true });
    }

    const tagsForCompat =
      data.tags !== undefined ? data.tags : listing.tags;
    const foodTypeForCompat =
      data.foodType !== undefined ? data.foodType : listing.foodType;
    assertFoodTypeTagCompatibility(foodTypeForCompat, tagsForCompat);

    if (availableAt !== undefined) {
      const availableAtDate = availableAt ? new Date(availableAt) : null;
      data.availableAt = availableAtDate;
      // Renew via edit: future Available Until reactivates expired listings
      if (availableAtDate && availableAtDate > new Date() && listing.status === "expired") {
        data.status = "active";
      }
    }

    if (quantity !== undefined && parseInt(quantity, 10) > 0 && listing.status === "sold_out") {
      data.status = "active";
    }

    try {
      const discountFields = parseDiscountUpdateFields(req.body, listing);
      if (discountFields) Object.assign(data, discountFields);
    } catch (err) {
      return res.status(err.statusCode || 400).json({ error: err.message });
    }

    const updated = await prisma.listing.update({
      where: { id: req.params.id },
      data,
      include: listingInclude,
    });

    // Keep shared product fields aligned across size siblings.
    if (updated.variantGroupId) {
      const shared = {};
      for (const key of [
        "name",
        "description",
        "imageUrl",
        "pickupLocation",
        "tags",
        "foodType",
        "category",
        "categories",
        "availableAt",
        "availabilityMode",
        "preparationTimeMinutes",
        "maxDailyOrders",
        "recurringEnabled",
        "recurringWeekdays",
        "recurringStartMinute",
        "recurringEndMinute",
        "recurringDailyLimit",
        "discountEnabled",
        "discountPercent",
        "discountStartsAt",
        "discountEndsAt",
      ]) {
        if (data[key] !== undefined) shared[key] = data[key];
      }
      if (Object.keys(shared).length > 0) {
        await prisma.listing.updateMany({
          where: {
            variantGroupId: updated.variantGroupId,
            sellerId: req.user.id,
            id: { not: updated.id },
          },
          data: shared,
        });
      }
    }

    res.json(await jsonListing(updated, req.user.id));
  })
);

router.patch(
  "/bulk/publish",
  requireUser,
  asyncHandler(async (req, res) => {
    const role = req.user.role || "buyer";
    if (!["seller", "super_admin"].includes(role)) {
      return res.status(403).json({
        error: "Enable selling in Profile before managing listings",
        code: "SELLER_REQUIRED",
      });
    }

    const sellerId = req.user.id;
    const drafts = await prisma.listing.findMany({
      where: {
        sellerId,
        campaignId: null,
        catalogType: { not: "PLAN" },
        status: "draft",
      },
      select: { id: true },
    });

    if (drafts.length === 0) {
      return res.status(400).json({
        error: "No draft listings to publish.",
        publishedCount: 0,
      });
    }

    const result = await prisma.listing.updateMany({
      where: { id: { in: drafts.map((row) => row.id) }, sellerId },
      data: { status: "active" },
    });

    res.json({ publishedCount: result.count });
  })
);

router.patch(
  "/bulk/pause",
  requireUser,
  asyncHandler(async (req, res) => {
    const role = req.user.role || "buyer";
    if (!["seller", "super_admin"].includes(role)) {
      return res.status(403).json({
        error: "Enable selling in Profile before managing listings",
        code: "SELLER_REQUIRED",
      });
    }

    const sellerId = req.user.id;
    await expireDueListings(prisma, { sellerId });

    const candidates = await prisma.listing.findMany({
      where: {
        sellerId,
        campaignId: null,
        catalogType: { not: "PLAN" },
        status: { in: ["active", "sold_out"] },
      },
      select: { id: true },
    });

    const eligibleIds = [];
    for (const listing of candidates) {
      if (await listingInActiveCampaign(prisma, listing)) continue;
      eligibleIds.push(listing.id);
    }

    if (eligibleIds.length === 0) {
      return res.status(400).json({
        error: "No listings are currently available to pause.",
        pausedCount: 0,
      });
    }

    const result = await prisma.listing.updateMany({
      where: { id: { in: eligibleIds }, sellerId },
      data: { status: "paused" },
    });

    res.json({ pausedCount: result.count });
  })
);

router.patch(
  "/bulk/resume",
  requireUser,
  asyncHandler(async (req, res) => {
    const role = req.user.role || "buyer";
    if (!["seller", "super_admin"].includes(role)) {
      return res.status(403).json({
        error: "Enable selling in Profile before managing listings",
        code: "SELLER_REQUIRED",
      });
    }

    const sellerId = req.user.id;
    await expireDueListings(prisma, { sellerId });

    const candidates = await prisma.listing.findMany({
      where: {
        sellerId,
        campaignId: null,
        catalogType: { not: "PLAN" },
        status: "paused",
      },
      select: {
        id: true,
        availabilityMode: true,
        catalogType: true,
        campaignId: true,
        status: true,
      },
    });

    const eligibleIds = [];
    for (const listing of candidates) {
      if (await listingInActiveCampaign(prisma, listing)) continue;
      eligibleIds.push(listing.id);
    }

    if (eligibleIds.length === 0) {
      return res.status(400).json({
        error: "No paused listings are eligible to renew.",
        resumedCount: 0,
      });
    }

    const result = await prisma.listing.updateMany({
      where: { id: { in: eligibleIds }, sellerId },
      data: { status: "active" },
    });

    res.json({ resumedCount: result.count });
  })
);

router.patch(
  "/:id/publish",
  requireUser,
  asyncHandler(async (req, res) => {
    let listing = await prisma.listing.findUnique({
      where: { id: req.params.id },
      include: listingInclude,
    });

    if (!listing) {
      return res.status(404).json({ error: "Listing not found" });
    }

    if (listing.sellerId !== req.user.id) {
      return res.status(403).json({ error: "Not allowed to publish this listing" });
    }

    if (await rejectCommittedCampaignProductMutation(listing, res)) return;

    if (listing.status === "active") {
      return res.status(400).json({ error: "Listing is already published" });
    }

    if (listing.status !== "draft") {
      return res.status(400).json({
        error: `Cannot publish a listing with status "${listing.status}"`,
      });
    }

    const ids = await draftIdsToPublish(prisma, listing);
    await prisma.listing.updateMany({
      where: { id: { in: ids }, sellerId: req.user.id },
      data: { status: "active" },
    });

    const updated = await prisma.listing.findUnique({
      where: { id: listing.id },
      include: listingInclude,
    });
    res.json(await jsonListing(updated, req.user.id));
  })
);

router.patch(
  "/:id/pause",
  requireUser,
  asyncHandler(async (req, res) => {
    let listing = await prisma.listing.findUnique({
      where: { id: req.params.id },
    });

    if (!listing) {
      return res.status(404).json({ error: "Listing not found" });
    }

    if (listing.sellerId !== req.user.id) {
      return res.status(403).json({ error: "Not allowed to pause this listing" });
    }

    if (await rejectCommittedCampaignProductMutation(listing, res)) return;

    listing = await expireListingIfDue(prisma, listing);

    if (listing.status === "paused") {
      return res.status(400).json({ error: "Listing is already paused" });
    }

    if (listing.status === "inactive") {
      return res.status(400).json({ error: "Cannot pause a removed listing" });
    }

    if (listing.status === "draft") {
      return res.status(400).json({
        error: "Publish this listing before pausing it.",
      });
    }

    if (listing.status === "expired") {
      return res.status(400).json({
        error: "Cannot pause an expired listing. Renew it first.",
      });
    }

    if (listing.status !== "active" && listing.status !== "sold_out") {
      return res.status(400).json({
        error: `Cannot pause a listing with status "${listing.status}"`,
      });
    }

    const updated = await prisma.listing.update({
      where: { id: listing.id },
      data: { status: "paused" },
      include: listingInclude,
    });

    res.json(await jsonListing(updated, req.user.id));
  })
);

router.patch(
  "/:id/resume",
  requireUser,
  asyncHandler(async (req, res) => {
    let listing = await prisma.listing.findUnique({
      where: { id: req.params.id },
    });

    if (!listing) {
      return res.status(404).json({ error: "Listing not found" });
    }

    if (listing.sellerId !== req.user.id) {
      return res.status(403).json({ error: "Not allowed to resume this listing" });
    }

    if (await rejectCommittedCampaignProductMutation(listing, res)) return;

    listing = await expireListingIfDue(prisma, listing);

    if (listing.status === "expired") {
      return res.status(400).json({
        error: "Listing has expired. Renew it with a new Available Until time.",
      });
    }

    if (listing.status === "active") {
      return res.status(400).json({ error: "Listing is already active" });
    }

    if (listing.status !== "paused") {
      return res.status(400).json({
        error: `Cannot resume a listing with status "${listing.status}"`,
      });
    }

    const updated = await prisma.listing.update({
      where: { id: listing.id },
      data: { status: "active" },
      include: listingInclude,
    });

    res.json(await jsonListing(updated, req.user.id));
  })
);

router.patch(
  "/:id/renew",
  requireUser,
  asyncHandler(async (req, res) => {
    let listing = await prisma.listing.findUnique({
      where: { id: req.params.id },
    });

    if (!listing) {
      return res.status(404).json({ error: "Listing not found" });
    }

    if (listing.sellerId !== req.user.id) {
      return res.status(403).json({ error: "Not allowed to renew this listing" });
    }

    if (await rejectCommittedCampaignProductMutation(listing, res)) return;

    listing = await expireListingIfDue(prisma, listing);

    if (listing.status !== "expired") {
      return res.status(400).json({
        error: `Only expired listings can be renewed (current status: "${listing.status}")`,
      });
    }

    const { availableAt } = req.body;
    if (!availableAt) {
      return res.status(400).json({ error: "availableAt is required to renew" });
    }

    const availableAtDate = new Date(availableAt);
    if (Number.isNaN(availableAtDate.getTime())) {
      return res.status(400).json({ error: "availableAt must be a valid date" });
    }
    if (availableAtDate <= new Date()) {
      return res.status(400).json({
        error: "Available Until must be in the future",
      });
    }

    const updated = await prisma.listing.update({
      where: { id: listing.id },
      data: {
        availableAt: availableAtDate,
        status: "active",
      },
      include: listingInclude,
    });

    res.json(await jsonListing(updated, req.user.id));
  })
);

router.delete(
  "/:id",
  requireUser,
  asyncHandler(async (req, res) => {
    const listing = await prisma.listing.findUnique({
      where: { id: req.params.id },
    });

    if (!listing) {
      return res.status(404).json({ error: "Listing not found" });
    }

    if (listing.sellerId !== req.user.id) {
      return res.status(403).json({ error: "Not allowed to delete this listing" });
    }

    if (await listingInActiveCampaign(prisma, listing)) {
      return res.status(400).json({ error: ACTIVE_CAMPAIGN_DELETE_ERROR });
    }

    if (await rejectCommittedCampaignProductMutation(listing, res)) return;

    await prisma.listing.update({
      where: { id: req.params.id },
      data: { status: "inactive" },
    });

    res.json({ success: true });
  })
);

module.exports = router;
