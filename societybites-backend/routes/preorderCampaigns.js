const express = require("express");
const prisma = require("../lib/prisma");
const { asyncHandler } = require("../utils/asyncHandler");
const { requireUser, requireJoinedSociety } = require("../middleware/requireUser");
const { serializeListing } = require("../utils/listingSerializer");
const { serializeOrder } = require("../utils/listingSerializer");
const {
  parseFoodType,
  assertFoodTypeTagCompatibility,
} = require("../utils/foodType");
const {
  parseListingCategories,
  categoryWriteFields,
} = require("../utils/listingCategories");
const {
  CAMPAIGN_STATUSES,
  parseDate,
  assertCampaignTimeline,
  normalizeFulfilmentMethods,
  normalizeInventoryMode,
  lazyCloseCampaign,
  campaignHasOrders,
  serializeCampaign,
  requireSeller,
  requireCampaignOwner,
  buildCampaignSummary,
} = require("../lib/preorder");
const {
  listDiscoverableCampaigns,
  assertBuyerCanViewCampaign,
} = require("../lib/nearbyDiscovery");

const router = express.Router();

const campaignInclude = {
  seller: { include: { society: true, flat: true } },
  products: {
    include: {
      seller: { include: { society: true, flat: true } },
      reviews: { select: { rating: true } },
    },
    orderBy: { createdAt: "asc" },
  },
};

/** Writes stay in the txn; nested seller/society/flat reads happen after commit. */
const CAMPAIGN_WRITE_TX = { maxWait: 10000, timeout: 15000 };

function pickText(...values) {
  for (const value of values) {
    if (value == null) continue;
    const text = String(value).trim();
    if (text && text !== "null") return text;
  }
  return null;
}

function mergeCampaignProductFromSource(product, source) {
  if (!product) return product;
  if (!source) return product;
  return {
    ...product,
    imageUrl: pickText(product.imageUrl, source.imageUrl),
    weightUnit: pickText(product.weightUnit, source.weightUnit),
    weightValue: pickText(product.weightValue, source.weightValue),
    description: pickText(product.description, source.description),
  };
}

async function loadSourceListingsById(ids) {
  const unique = [...new Set((ids || []).filter(Boolean).map(String))];
  if (!unique.length) return new Map();
  const rows = await prisma.listing.findMany({
    where: { id: { in: unique } },
    select: {
      id: true,
      imageUrl: true,
      weightUnit: true,
      weightValue: true,
      description: true,
    },
  });
  return new Map(rows.map((row) => [row.id, row]));
}

async function serializeCampaignWithProducts(campaign, viewerUserId) {
  const base = serializeCampaign(campaign);
  const products = campaign.products || [];
  const sources = await loadSourceListingsById(
    products.map((product) => product.sourceListingId)
  );

  // Repair older campaign copies that were saved without image/portion.
  const repairs = [];
  for (const product of products) {
    const source = product.sourceListingId
      ? sources.get(String(product.sourceListingId))
      : null;
    if (!source) continue;
    const data = {};
    if (!pickText(product.imageUrl) && pickText(source.imageUrl)) {
      data.imageUrl = pickText(source.imageUrl);
    }
    if (!pickText(product.weightUnit) && pickText(source.weightUnit)) {
      data.weightUnit = pickText(source.weightUnit);
    }
    if (!pickText(product.weightValue) && pickText(source.weightValue)) {
      data.weightValue = pickText(source.weightValue);
    }
    if (!pickText(product.description) && pickText(source.description)) {
      data.description = pickText(source.description);
    }
    if (Object.keys(data).length) {
      repairs.push(
        prisma.listing.update({ where: { id: product.id }, data }).catch(() => null)
      );
      Object.assign(product, data);
    }
  }
  if (repairs.length) {
    await Promise.all(repairs);
  }

  base.products = products.map((product) => {
    const source = product.sourceListingId
      ? sources.get(String(product.sourceListingId))
      : null;
    return serializeListing(mergeCampaignProductFromSource(product, source), {
      viewerUserId,
    });
  });
  return base;
}

async function assertPreorderCatalogSource(user, product) {
  const listingId = product && product.listingId;
  if (!listingId) return null;
  const source = await prisma.listing.findUnique({
    where: { id: String(listingId) },
  });
  if (!source || source.sellerId !== user.id || source.campaignId) {
    const err = new Error("Choose an item from your pre-order catalog.");
    err.statusCode = 400;
    throw err;
  }
  if ((source.catalogType || "REGULAR") !== "PREORDER") {
    const err = new Error(
      "Campaign products must be selected from your pre-order catalog."
    );
    err.statusCode = 400;
    throw err;
  }
  return source;
}

function buildProductData(user, campaign, product, sourceListing = null) {
  if (!product || !product.name || product.price === undefined) {
    const err = new Error("Each product needs name and price");
    err.statusCode = 400;
    throw err;
  }
  const inventoryMode = normalizeInventoryMode(product.inventoryMode);
  const foodType = parseFoodType(product.foodType, { required: true });
  const tags = Array.isArray(product.tags) ? product.tags : [];
  assertFoodTypeTagCompatibility(foodType, tags);
  let quantity = 0;
  if (inventoryMode === "limited") {
    quantity = parseInt(product.quantity ?? product.maxQuantity, 10);
    if (!quantity || quantity < 1) {
      const err = new Error(`Limited product "${product.name}" needs quantity >= 1`);
      err.statusCode = 400;
      throw err;
    }
  }
  let categoryFields = { categories: [], category: null };
  try {
    const parsed = parseListingCategories(product, { required: false });
    if (parsed) categoryFields = categoryWriteFields(parsed);
    else if (product.category) {
      categoryFields = { categories: [String(product.category)], category: String(product.category) };
    }
  } catch (_) {
    if (product.category) {
      categoryFields = {
        categories: [String(product.category)],
        category: String(product.category),
      };
    }
  }
  const merged = mergeCampaignProductFromSource(product, sourceListing);
  return {
    sellerId: user.id,
    societyId: user.societyId,
    campaignId: campaign.id,
    name: product.name,
    description: merged.description,
    price: parseFloat(product.price),
    quantity,
    inventoryMode,
    imageUrl: merged.imageUrl,
    weightUnit: merged.weightUnit,
    weightValue: merged.weightValue,
    tags,
    foodType,
    ...categoryFields,
    pickupLocation:
      product.pickupLocation ||
      sourceListing?.pickupLocation ||
      "My Home (Verified)",
    status: "active",
    catalogType: "PREORDER",
    sourceListingId: product.listingId ? String(product.listingId) : null,
  };
}

router.get(
  "/",
  requireUser,
  asyncHandler(async (req, res) => {
    const societyId = requireJoinedSociety(req, res);
    if (!societyId) return;

    const { sellerId, status } = req.query;
    const campaigns = await listDiscoverableCampaigns({
      buyer: req.user,
      sellerId,
      status,
    });

    res.json(
      await Promise.all(
        campaigns.map((campaign) =>
          serializeCampaignWithProducts(campaign, req.user.id)
        )
      )
    );
  })
);

router.get(
  "/:id",
  requireUser,
  asyncHandler(async (req, res) => {
    const societyId = requireJoinedSociety(req, res);
    if (!societyId) return;

    let campaign = await prisma.preOrderCampaign.findUnique({
      where: { id: req.params.id },
      include: campaignInclude,
    });
    try {
      campaign = await assertBuyerCanViewCampaign({ buyer: req.user, campaign });
    } catch (err) {
      return res.status(err.statusCode || 404).json({ error: err.message });
    }
    if (!campaign) {
      return res.status(404).json({ error: "Pre-order campaign not found" });
    }
    const previousStatus = campaign.status;
    campaign = await lazyCloseCampaign(campaign);
    if (campaign.status !== previousStatus || !campaign.products) {
      campaign = await prisma.preOrderCampaign.findUnique({
        where: { id: req.params.id },
        include: campaignInclude,
      });
      try {
        campaign = await assertBuyerCanViewCampaign({
          buyer: req.user,
          campaign,
        });
      } catch (err) {
        return res.status(err.statusCode || 404).json({ error: err.message });
      }
    }
    res.json(await serializeCampaignWithProducts(campaign, req.user.id));
  })
);

router.get(
  "/:id/summary",
  requireUser,
  asyncHandler(async (req, res) => {
    requireSeller(req.user);
    let campaign = await prisma.preOrderCampaign.findUnique({
      where: { id: req.params.id },
    });
    if (!campaign) {
      return res.status(404).json({ error: "Pre-order campaign not found" });
    }
    requireCampaignOwner(req.user, campaign);
    campaign = await lazyCloseCampaign(campaign);
    const summary = await buildCampaignSummary(campaign);
    res.json(summary);
  })
);

router.get(
  "/:id/orders",
  requireUser,
  asyncHandler(async (req, res) => {
    requireSeller(req.user);
    const campaign = await prisma.preOrderCampaign.findUnique({
      where: { id: req.params.id },
    });
    if (!campaign) {
      return res.status(404).json({ error: "Pre-order campaign not found" });
    }
    requireCampaignOwner(req.user, campaign);

    const { status } = req.query;
    const orders = await prisma.order.findMany({
      where: {
        campaignId: campaign.id,
        type: "pre_order",
        ...(status ? { status: String(status) } : {}),
      },
      include: {
        buyer: {
          include: {
            flat: true,
            society: true,
          },
        },
        items: {
          include: {
            listing: {
              include: {
                seller: { include: { flat: true } },
                reviews: { select: { rating: true } },
              },
            },
          },
        },
        reviews: { select: { id: true } },
      },
      orderBy: { createdAt: "desc" },
    });

    res.json(orders.map((order) => serializeOrder(order, { viewerUserId: req.user.id })));
  })
);

router.post(
  "/",
  requireUser,
  asyncHandler(async (req, res) => {
    requireSeller(req.user);

    const title = typeof req.body?.title === "string" ? req.body.title.trim() : "";
    if (!title) {
      return res.status(400).json({ error: "title is required" });
    }

    const orderOpenAt = parseDate(req.body.orderOpenAt, "orderOpenAt");
    const orderCutoffAt = parseDate(req.body.orderCutoffAt, "orderCutoffAt");
    const fulfilmentAt = parseDate(req.body.fulfilmentAt, "fulfilmentAt");
    assertCampaignTimeline(orderOpenAt, orderCutoffAt, fulfilmentAt);

    const status = req.body.status ? String(req.body.status) : "draft";
    if (!CAMPAIGN_STATUSES.includes(status) || status === "closed") {
      return res.status(400).json({ error: "status must be draft, open, or cancelled" });
    }

    const offeredFulfilmentMethods = normalizeFulfilmentMethods(
      req.body.offeredFulfilmentMethods
    );
    const defaultDeliveryCharge = Number(req.body.defaultDeliveryCharge || 0);
    if (Number.isNaN(defaultDeliveryCharge) || defaultDeliveryCharge < 0) {
      return res.status(400).json({ error: "defaultDeliveryCharge must be >= 0" });
    }

    const products = Array.isArray(req.body.products) ? req.body.products : [];
    const sourcesByListingId = new Map();
    for (const product of products) {
      const source = await assertPreorderCatalogSource(req.user, product);
      if (product.listingId && source) {
        sourcesByListingId.set(String(product.listingId), source);
      }
    }

    const created = await prisma.$transaction(async (tx) => {
      const row = await tx.preOrderCampaign.create({
        data: {
          sellerId: req.user.id,
          societyId: req.user.societyId,
          title,
          description: req.body.description || null,
          coverImageUrl:
            typeof req.body.coverImageUrl === "string"
              ? req.body.coverImageUrl.trim() || null
              : null,
          fulfilmentNotes:
            typeof req.body.fulfilmentNotes === "string"
              ? req.body.fulfilmentNotes.trim() || null
              : null,
          orderOpenAt,
          orderCutoffAt,
          fulfilmentAt,
          status,
          offeredFulfilmentMethods,
          defaultDeliveryCharge,
        },
      });

      for (const product of products) {
        const source = product.listingId
          ? sourcesByListingId.get(String(product.listingId))
          : null;
        await tx.listing.create({
          data: buildProductData(req.user, row, product, source),
        });
      }

      return row;
    }, CAMPAIGN_WRITE_TX);

    const campaign = await prisma.preOrderCampaign.findUnique({
      where: { id: created.id },
      include: campaignInclude,
    });

    res
      .status(201)
      .json(await serializeCampaignWithProducts(campaign, req.user.id));
  })
);

router.patch(
  "/:id",
  requireUser,
  asyncHandler(async (req, res) => {
    requireSeller(req.user);

    const existing = await prisma.preOrderCampaign.findUnique({
      where: { id: req.params.id },
      include: { products: true },
    });
    if (!existing) {
      return res.status(404).json({ error: "Pre-order campaign not found" });
    }
    if (existing.sellerId !== req.user.id) {
      return res.status(403).json({ error: "Not allowed to update this campaign" });
    }

    const hasOrders = await campaignHasOrders(existing.id);
    if (hasOrders) {
      const protectedFields = [
        "title",
        "orderOpenAt",
        "orderCutoffAt",
        "fulfilmentAt",
        "offeredFulfilmentMethods",
        "defaultDeliveryCharge",
        "products",
      ];
      if (protectedFields.some((field) => req.body[field] !== undefined)) {
        return res.status(400).json({
          error: "Campaign settings cannot be changed after orders have been placed.",
        });
      }
      if (
        req.body.status !== undefined &&
        req.body.status !== existing.status &&
        !(existing.status === "open" && req.body.status === "closed")
      ) {
        return res.status(400).json({
          error: "Only closing orders is allowed after orders have been placed.",
        });
      }
    }

    const data = {};
    if (req.body.title !== undefined) {
      const title = String(req.body.title).trim();
      if (!title) return res.status(400).json({ error: "title cannot be empty" });
      data.title = title;
    }
    if (req.body.description !== undefined) {
      data.description = req.body.description || null;
    }
    if (req.body.coverImageUrl !== undefined) {
      data.coverImageUrl =
        typeof req.body.coverImageUrl === "string"
          ? req.body.coverImageUrl.trim() || null
          : null;
    }
    if (req.body.fulfilmentNotes !== undefined) {
      data.fulfilmentNotes =
        typeof req.body.fulfilmentNotes === "string"
          ? req.body.fulfilmentNotes.trim() || null
          : null;
    }
    if (req.body.status !== undefined) {
      if (!CAMPAIGN_STATUSES.includes(req.body.status)) {
        return res.status(400).json({ error: "Invalid campaign status" });
      }
      data.status = req.body.status;
    }
    if (req.body.offeredFulfilmentMethods !== undefined) {
      data.offeredFulfilmentMethods = normalizeFulfilmentMethods(
        req.body.offeredFulfilmentMethods
      );
    }
    if (req.body.defaultDeliveryCharge !== undefined) {
      const charge = Number(req.body.defaultDeliveryCharge);
      if (Number.isNaN(charge) || charge < 0) {
        return res.status(400).json({ error: "defaultDeliveryCharge must be >= 0" });
      }
      data.defaultDeliveryCharge = charge;
    }

    const orderOpenAt = req.body.orderOpenAt !== undefined
      ? parseDate(req.body.orderOpenAt, "orderOpenAt")
      : existing.orderOpenAt;
    const orderCutoffAt = req.body.orderCutoffAt !== undefined
      ? parseDate(req.body.orderCutoffAt, "orderCutoffAt")
      : existing.orderCutoffAt;
    const fulfilmentAt = req.body.fulfilmentAt !== undefined
      ? parseDate(req.body.fulfilmentAt, "fulfilmentAt")
      : existing.fulfilmentAt;
    assertCampaignTimeline(orderOpenAt, orderCutoffAt, fulfilmentAt);
    if (req.body.orderOpenAt !== undefined) data.orderOpenAt = orderOpenAt;
    if (req.body.orderCutoffAt !== undefined) data.orderCutoffAt = orderCutoffAt;
    if (req.body.fulfilmentAt !== undefined) data.fulfilmentAt = fulfilmentAt;

    const sourcesByListingId = new Map();
    if (Array.isArray(req.body.products)) {
      if (hasOrders) {
        return res.status(400).json({
          error: "Cannot replace campaign products after orders have been placed",
        });
      }
      for (const product of req.body.products) {
        const source = await assertPreorderCatalogSource(req.user, product);
        if (product.listingId && source) {
          sourcesByListingId.set(String(product.listingId), source);
        }
      }
    }

    await prisma.$transaction(async (tx) => {
      await tx.preOrderCampaign.update({
        where: { id: existing.id },
        data,
      });

      if (Array.isArray(req.body.products) && !hasOrders) {
        await tx.listing.deleteMany({ where: { campaignId: existing.id } });
        for (const product of req.body.products) {
          const source = product.listingId
            ? sourcesByListingId.get(String(product.listingId))
            : null;
          await tx.listing.create({
            data: buildProductData(req.user, existing, product, source),
          });
        }
      }
    }, CAMPAIGN_WRITE_TX);

    const campaign = await prisma.preOrderCampaign.findUnique({
      where: { id: existing.id },
      include: campaignInclude,
    });

    res.json(await serializeCampaignWithProducts(campaign, req.user.id));
  })
);

router.post(
  "/:id/products",
  requireUser,
  asyncHandler(async (req, res) => {
    requireSeller(req.user);
    const campaign = await prisma.preOrderCampaign.findUnique({
      where: { id: req.params.id },
    });
    if (!campaign) {
      return res.status(404).json({ error: "Pre-order campaign not found" });
    }
    if (campaign.sellerId !== req.user.id) {
      return res.status(403).json({ error: "Not allowed to update this campaign" });
    }
    if (campaign.status === "cancelled") {
      return res.status(400).json({ error: "Cannot add products to a cancelled campaign" });
    }

    const source = await assertPreorderCatalogSource(req.user, req.body);

    const listing = await prisma.listing.create({
      data: buildProductData(req.user, campaign, req.body, source),
      include: {
        seller: { include: { flat: true } },
        reviews: { select: { rating: true } },
      },
    });

    res.status(201).json(serializeListing(listing, { viewerUserId: req.user.id }));
  })
);

router.patch(
  "/:id/products/:productId",
  requireUser,
  asyncHandler(async (req, res) => {
    requireSeller(req.user);
    const campaign = await prisma.preOrderCampaign.findUnique({
      where: { id: req.params.id },
    });
    if (!campaign) {
      return res.status(404).json({ error: "Pre-order campaign not found" });
    }
    if (campaign.sellerId !== req.user.id) {
      return res.status(403).json({ error: "Not allowed to update this campaign" });
    }

    const listing = await prisma.listing.findUnique({
      where: { id: req.params.productId },
    });
    if (!listing || listing.campaignId !== campaign.id) {
      return res.status(404).json({ error: "Campaign product not found" });
    }

    if (await campaignHasOrders(campaign.id)) {
      return res.status(400).json({
        error: "This product cannot be changed because orders have already been placed.",
      });
    }

    const data = {};
    if (req.body.name !== undefined) {
      const name = String(req.body.name).trim();
      if (!name) {
        return res.status(400).json({ error: "Product name cannot be empty" });
      }
      data.name = name;
    }
    if (req.body.description !== undefined) data.description = req.body.description;
    if (req.body.price !== undefined) {
      const price = Number(req.body.price);
      if (!Number.isFinite(price) || price < 0) {
        return res.status(400).json({ error: "Product price must be >= 0" });
      }
      data.price = price;
    }
    if (req.body.imageUrl !== undefined) data.imageUrl = req.body.imageUrl;
    if (req.body.status !== undefined) data.status = req.body.status;
    if (req.body.inventoryMode !== undefined) {
      data.inventoryMode = normalizeInventoryMode(req.body.inventoryMode);
    }
    const mode = data.inventoryMode || listing.inventoryMode || "demand";
    if (req.body.quantity !== undefined || req.body.maxQuantity !== undefined) {
      if (mode === "limited") {
        const quantity = parseInt(req.body.quantity ?? req.body.maxQuantity, 10);
        if (!quantity || quantity < 1) {
          return res.status(400).json({ error: "Limited products need quantity >= 1" });
        }
        data.quantity = quantity;
      } else {
        data.quantity = 0;
      }
    } else if (data.inventoryMode === "demand") {
      data.quantity = 0;
    } else if (data.inventoryMode === "limited" && listing.quantity < 1) {
      return res.status(400).json({
        error: "Limited products need quantity >= 1",
      });
    }

    if (req.body.foodType !== undefined) {
      data.foodType = parseFoodType(req.body.foodType, { required: true });
    }
    if (req.body.tags !== undefined) {
      data.tags = Array.isArray(req.body.tags) ? req.body.tags : [];
    }
    assertFoodTypeTagCompatibility(
      data.foodType !== undefined ? data.foodType : listing.foodType,
      data.tags !== undefined ? data.tags : listing.tags
    );

    const updated = await prisma.listing.update({
      where: { id: listing.id },
      data,
      include: {
        seller: { include: { flat: true } },
        reviews: { select: { rating: true } },
      },
    });

    res.json(serializeListing(updated, { viewerUserId: req.user.id }));
  })
);

router.delete(
  "/:id/products/:productId",
  requireUser,
  asyncHandler(async (req, res) => {
    requireSeller(req.user);
    const campaign = await prisma.preOrderCampaign.findUnique({
      where: { id: req.params.id },
    });
    if (!campaign) {
      return res.status(404).json({ error: "Pre-order campaign not found" });
    }
    if (campaign.sellerId !== req.user.id) {
      return res.status(403).json({ error: "Not allowed to update this campaign" });
    }

    const listing = await prisma.listing.findUnique({
      where: { id: req.params.productId },
    });
    if (!listing || listing.campaignId !== campaign.id) {
      return res.status(404).json({ error: "Campaign product not found" });
    }
    if (await campaignHasOrders(campaign.id)) {
      return res.status(400).json({
        error: "This product cannot be removed because orders have already been placed.",
      });
    }

    await prisma.listing.delete({ where: { id: listing.id } });
    res.status(204).send();
  })
);

module.exports = router;
