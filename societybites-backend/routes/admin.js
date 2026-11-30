const express = require("express");
const prisma = require("../lib/prisma");
const { asyncHandler } = require("../utils/asyncHandler");
const { requireUser } = require("../middleware/requireUser");
const { requireAdmin, requireSuperAdmin } = require("../middleware/requireAdmin");
const { normalizeIndianPhone } = require("../utils/phone");
const {
  repairLegacyConsoleAdminSeller,
  isConsoleAdminUser,
} = require("../lib/consoleAdmin");
const {
  listAdminIssues,
  getAdminIssue,
  updateAdminIssue,
} = require("../lib/issueReports");
const {
  createCoupon,
  listCoupons,
  getCoupon,
  updateCoupon,
  setCouponStatus,
  assignEligibleUsers,
  assignEligibleSocieties,
} = require("../lib/coupons");
const { canonicalCityKey } = require("../lib/launchCity");
const {
  getAdminDashboardStats,
  getAdminDashboardCities,
  resolveAdminCityKey,
  societyIdsForCityKey,
  societyRecordWhere,
  mergeSocietyIdQuery,
  reviewCityWhere,
} = require("../lib/adminCityDashboard");
const {
  listServingCityRows,
  refreshServingCities,
  saveActiveCityKeys,
} = require("../lib/servingCities");
const { validateCityReachRadii } = require("../lib/sellingReach");
const {
  getAdminFssaiSummary,
  listAdminFssaiSubmissions,
  getAdminFssaiDocumentUrl,
  approveAdminFssai,
  rejectAdminFssai,
  listAdminFssaiAssistance,
  getAdminFssaiAssistanceDetail,
  updateAdminFssaiAssistance,
  REJECTION_PRESETS,
} = require("../lib/fssaiCompliance");
const {
  isFssaiSellingRequirementEnabled,
  setFssaiSellingRequirement,
} = require("../lib/fssaiRequirement");
const {
  isWhatsAppOrderNotificationsEnabled,
  setWhatsAppOrderNotifications,
} = require("../lib/whatsappSetting");
const {
  getPaymentProvider,
  setPaymentProvider,
} = require("../lib/payments/paymentSetting");
const {
  getDeliveryAdminPayload,
  setDeliveryProvider,
  setDeliveryAllowlist,
} = require("../lib/delivery/deliverySetting");
const {
  getSubscriptionsAdminPayload,
  setSubscriptionsMode,
  setSubscriptionsAllowlist,
} = require("../lib/subscriptions/subscriptionSetting");
const { sellerShareAmount } = require("../lib/payments/sellerShare");
const { listCouponSellerPayouts } = require("../lib/couponRecon");
const {
  listAddressProofs,
  getAddressProof,
  reviewAddressProof,
} = require("../lib/addressProofReview");
const {
  listKitchenMoves,
  getKitchenMove,
  reviewMoveAddressProof,
  sendMoveFssaiToReview,
  approveMoveFssai,
  rejectMoveFssai,
  approveKitchenMove,
  rejectKitchenMove,
  getMoveFssaiDocumentUrl,
} = require("../lib/kitchenMove");
const {
  listFestivalBanners,
  getFestivalBanner,
  createFestivalBanner,
  updateFestivalBanner,
  activateFestivalBanner,
  deactivateFestivalBanner,
} = require("../lib/festivalBanners");
const {
  getAdminGrowth,
  normalizeGrowthRange,
  normalizeGrowthMetric,
  parseGrowthWindow,
  listAdminGrowthMembers,
} = require("../lib/adminGrowth");
const {
  getPerformanceSummary,
  getPerformanceLeaderboard,
  getSellerPerformanceDetail,
  getSellerPerformanceOrders,
  getCampaignPerformance,
  getPerformanceExportCsv,
} = require("../lib/adminSellerPerformance");
const { getAdminOrderDetail } = require("../lib/adminOrderDetail");
const {
  parseStorefrontWrite,
  sellerRequestedSlugChange,
} = require("../lib/storefront");
const {
  getMarketingPushStatus,
  sendMarketingPush,
} = require("../lib/marketingPush");

const router = express.Router();

router.use(requireUser, requireAdmin);

router.use((req, res, next) => {
  if (req.method === "GET" || req.method === "HEAD") {
    return next();
  }
  return requireSuperAdmin(req, res, next);
});

// GET /admin/console-admins — super admin only (not exposed to view-only admins)
router.get(
  "/console-admins",
  requireSuperAdmin,
  asyncHandler(async (_req, res) => {
    const admins = await prisma.user.findMany({
      where: {
        OR: [{ consoleAdmin: true }, { role: "admin" }],
      },
      orderBy: { createdAt: "desc" },
      select: {
        id: true,
        name: true,
        phone: true,
        role: true,
        consoleAdmin: true,
        suspended: true,
        createdAt: true,
        society: { select: { name: true } },
      },
    });
    for (let i = 0; i < admins.length; i++) {
      if (admins[i].role === "admin" && !admins[i].consoleAdmin) {
        admins[i] = await repairLegacyConsoleAdminSeller(admins[i], {
          society: { select: { name: true } },
        });
      }
    }
    res.json({ admins });
  })
);

// POST /admin/console-admins { phone } — grant view-only console access
router.post(
  "/console-admins",
  asyncHandler(async (req, res) => {
    const phone = normalizeIndianPhone(req.body && req.body.phone);
    if (!phone) {
      return res.status(400).json({ error: "Valid Indian mobile number required" });
    }

    const user = await prisma.user.findUnique({ where: { phone } });
    if (!user) {
      return res.status(404).json({ error: "No user found with this mobile number" });
    }
    if (user.role === "super_admin") {
      return res.status(400).json({ error: "User is already a super admin" });
    }
    if (user.suspended) {
      return res.status(400).json({
        error: "Cannot grant console access to a suspended user",
      });
    }
    if (user.consoleAdmin) {
      return res.json({ user, alreadyAdmin: true });
    }
    if (user.role === "admin") {
      const repaired = await repairLegacyConsoleAdminSeller(user, {
        society: true,
        flat: true,
      });
      return res.json({ user: repaired, alreadyAdmin: true });
    }

    const updated = await prisma.user.update({
      where: { id: user.id },
      data: { consoleAdmin: true },
      include: { society: true, flat: true },
    });

    await prisma.auditLog.create({
      data: {
        adminId: req.user.id,
        action: "grant_console_admin",
        target: user.id,
        details: JSON.stringify({ phone }),
      },
    });

    res.json({ user: updated });
  })
);

// DELETE /admin/console-admins/:userId — revoke view-only console access
router.delete(
  "/console-admins/:userId",
  asyncHandler(async (req, res) => {
    const user = await prisma.user.findUnique({ where: { id: req.params.userId } });
    if (!user) {
      return res.status(404).json({ error: "User not found" });
    }
    if (!isConsoleAdminUser(user)) {
      return res.status(400).json({ error: "User is not a console admin" });
    }

    const data = { consoleAdmin: false };
    if (user.role === "admin") {
      data.role = "buyer";
    }

    const updated = await prisma.user.update({
      where: { id: user.id },
      data,
      include: { society: true, flat: true },
    });

    await prisma.auditLog.create({
      data: {
        adminId: req.user.id,
        action: "revoke_console_admin",
        target: user.id,
        details: JSON.stringify({ phone: user.phone }),
      },
    });

    res.json({ user: updated });
  })
);

// GET /admin/dashboard — optional ?cityKey= for active serving cities only
router.get(
  "/dashboard",
  asyncHandler(async (req, res) => {
    const cityKey = await resolveAdminCityKey(req.query);
    const payload = await getAdminDashboardStats(prisma, { cityKey });
    res.json(payload);
  })
);

// GET /admin/dashboard/cities — one row per active serving city (7d order metrics)
router.get(
  "/dashboard/cities",
  asyncHandler(async (req, res) => {
    res.json(await getAdminDashboardCities(prisma));
  })
);

// GET /admin/performance/summary — seller sales KPIs (read-only)
router.get(
  "/performance/summary",
  asyncHandler(async (req, res) => {
    const payload = await getPerformanceSummary(prisma, req.query);
    res.json(payload);
  })
);

router.get(
  "/performance/sellers",
  asyncHandler(async (req, res) => {
    const payload = await getPerformanceLeaderboard(prisma, req.query);
    res.json(payload);
  })
);

router.get(
  "/performance/sellers/:sellerId",
  asyncHandler(async (req, res) => {
    const payload = await getSellerPerformanceDetail(
      prisma,
      req.params.sellerId,
      req.query
    );
    res.json(payload);
  })
);

router.get(
  "/performance/sellers/:sellerId/orders",
  asyncHandler(async (req, res) => {
    const payload = await getSellerPerformanceOrders(
      prisma,
      req.params.sellerId,
      req.query
    );
    res.json(payload);
  })
);

router.get(
  "/performance/campaigns",
  asyncHandler(async (req, res) => {
    const payload = await getCampaignPerformance(prisma, req.query);
    res.json(payload);
  })
);

router.get(
  "/performance/export",
  asyncHandler(async (req, res) => {
    const csv = await getPerformanceExportCsv(prisma, req.query);
    res.setHeader("Content-Type", "text/csv; charset=utf-8");
    res.setHeader(
      "Content-Disposition",
      'attachment; filename="seller-performance.csv"'
    );
    res.send(csv);
  })
);

// GET /admin/growth?range=day|week|month|quarter|half_year|year — read-only (console + super admin)
router.get(
  "/growth",
  asyncHandler(async (req, res) => {
    const range = normalizeGrowthRange(req.query.range);
    if (!range) {
      return res.status(400).json({
        error:
          "Invalid range. Use day, week, month, quarter, half_year, or year.",
      });
    }
    const cityKey = await resolveAdminCityKey(req.query);
    const societyIds = cityKey
      ? await societyIdsForCityKey(prisma, cityKey)
      : null;
    const payload = await getAdminGrowth(prisma, range, {
      societyIds,
      cityKey,
    });
    res.json(payload);
  })
);

// GET /admin/growth/members?metric=accounts|buyers|sellers&start=&end= — contact list for a bucket
router.get(
  "/growth/members",
  asyncHandler(async (req, res) => {
    const metric = normalizeGrowthMetric(req.query.metric);
    if (!metric) {
      return res.status(400).json({
        error: "Invalid metric. Use accounts, buyers, or sellers.",
      });
    }
    const window = parseGrowthWindow(req.query.start, req.query.end);
    if (!window) {
      return res.status(400).json({
        error: "Invalid start/end ISO datetimes (end must be after start).",
      });
    }
    const cityKey = await resolveAdminCityKey(req.query);
    const societyIds = cityKey
      ? await societyIdsForCityKey(prisma, cityKey)
      : null;
    const members = await listAdminGrowthMembers(
      prisma,
      metric,
      window.start,
      window.end,
      societyIds
    );
    res.json({
      metric,
      start: window.start.toISOString(),
      end: window.end.toISOString(),
      members,
    });
  })
);

router.get(
  "/fssai/summary",
  asyncHandler(async (_req, res) => {
    const summary = await getAdminFssaiSummary();
    res.json(summary);
  })
);

router.get(
  "/fssai/submissions",
  asyncHandler(async (req, res) => {
    const records = await listAdminFssaiSubmissions({ status: req.query.status });
    res.json({ records });
  })
);

router.get(
  "/fssai/submissions/:sellerId/document-url",
  asyncHandler(async (req, res) => {
    const payload = await getAdminFssaiDocumentUrl(req.user, req.params.sellerId);
    res.json(payload);
  })
);

router.post(
  "/fssai/submissions/:sellerId/approve",
  asyncHandler(async (req, res) => {
    const fssai = await approveAdminFssai(req.user, req.params.sellerId);
    res.json({ fssai });
  })
);

router.post(
  "/fssai/submissions/:sellerId/reject",
  asyncHandler(async (req, res) => {
    const fssai = await rejectAdminFssai(req.user, req.params.sellerId, req.body);
    res.json({ fssai, rejectionPresets: REJECTION_PRESETS });
  })
);

router.get(
  "/festival-banners",
  asyncHandler(async (_req, res) => {
    const banners = await listFestivalBanners();
    res.json({ banners });
  })
);

router.get(
  "/festival-banners/:id",
  asyncHandler(async (req, res) => {
    const banner = await getFestivalBanner(req.params.id);
    res.json({ banner });
  })
);

router.post(
  "/festival-banners",
  asyncHandler(async (req, res) => {
    const banner = await createFestivalBanner(req.body);
    res.status(201).json({ banner });
  })
);

router.patch(
  "/festival-banners/:id",
  asyncHandler(async (req, res) => {
    const banner = await updateFestivalBanner(req.params.id, req.body);
    res.json({ banner });
  })
);

router.post(
  "/festival-banners/:id/activate",
  asyncHandler(async (req, res) => {
    const banner = await activateFestivalBanner(req.params.id, req.user);
    res.json({ banner });
  })
);

router.post(
  "/festival-banners/:id/deactivate",
  asyncHandler(async (req, res) => {
    const banner = await deactivateFestivalBanner(req.params.id, req.user);
    res.json({ banner });
  })
);

router.get(
  "/address-proofs",
  asyncHandler(async (req, res) => {
    const records = await listAddressProofs({ status: req.query.status });
    res.json({ records });
  })
);

router.get(
  "/address-proofs/:userId",
  asyncHandler(async (req, res) => {
    const record = await getAddressProof(req.params.userId);
    res.json({ record });
  })
);

router.post(
  "/address-proofs/:userId/review",
  asyncHandler(async (req, res) => {
    const record = await reviewAddressProof({
      adminUser: req.user,
      userId: req.params.userId,
      status: req.body && req.body.status,
    });
    res.json({ record });
  })
);

router.get(
  "/kitchen-moves",
  asyncHandler(async (req, res) => {
    const moves = await listKitchenMoves({ status: req.query.status });
    res.json({ moves });
  })
);

router.get(
  "/kitchen-moves/:id",
  asyncHandler(async (req, res) => {
    const move = await getKitchenMove(req.params.id);
    res.json({ move });
  })
);

router.get(
  "/kitchen-moves/:id/fssai-document-url",
  asyncHandler(async (req, res) => {
    const document = await getMoveFssaiDocumentUrl(req.params.id);
    res.json(document);
  })
);

router.post(
  "/kitchen-moves/:id/address-proof",
  asyncHandler(async (req, res) => {
    const move = await reviewMoveAddressProof({
      adminUser: req.user,
      id: req.params.id,
      status: req.body && req.body.status,
    });
    res.json({ move });
  })
);

router.post(
  "/kitchen-moves/:id/fssai/needs-review",
  asyncHandler(async (req, res) => {
    const move = await sendMoveFssaiToReview({
      adminUser: req.user,
      id: req.params.id,
    });
    res.json({ move });
  })
);

router.post(
  "/kitchen-moves/:id/fssai/approve",
  asyncHandler(async (req, res) => {
    const move = await approveMoveFssai({
      adminUser: req.user,
      id: req.params.id,
    });
    res.json({ move });
  })
);

router.post(
  "/kitchen-moves/:id/fssai/reject",
  asyncHandler(async (req, res) => {
    const move = await rejectMoveFssai({
      adminUser: req.user,
      id: req.params.id,
      reason: req.body && req.body.rejectionReason,
    });
    res.json({ move });
  })
);

router.post(
  "/kitchen-moves/:id/approve",
  asyncHandler(async (req, res) => {
    const move = await approveKitchenMove({
      adminUser: req.user,
      id: req.params.id,
    });
    res.json({ move });
  })
);

router.post(
  "/kitchen-moves/:id/reject",
  asyncHandler(async (req, res) => {
    const move = await rejectKitchenMove({
      adminUser: req.user,
      id: req.params.id,
      reason: req.body && req.body.rejectionReason,
    });
    res.json({ move });
  })
);

router.get(
  "/fssai/assistance",
  asyncHandler(async (req, res) => {
    const requests = await listAdminFssaiAssistance({ status: req.query.status });
    res.json({ requests });
  })
);

router.get(
  "/fssai/assistance/:id",
  asyncHandler(async (req, res) => {
    const request = await getAdminFssaiAssistanceDetail(req.params.id);
    res.json({ request });
  })
);

router.patch(
  "/fssai/assistance/:id",
  asyncHandler(async (req, res) => {
    const request = await updateAdminFssaiAssistance(
      req.params.id,
      req.body,
      req.user
    );
    const detail = await getAdminFssaiAssistanceDetail(request.id);
    res.json({ request: detail });
  })
);

// GET /admin/users
router.get(
  "/users",
  asyncHandler(async (req, res) => {
    const { search, role, societyId, page = 1, limit = 50 } = req.query;
    const take = parseInt(limit, 10);
    const skip = (parseInt(page, 10) - 1) * take;

    const roleKey = role ? String(role) : null;
    const searchText = search ? String(search).trim() : "";
    const searchOr = searchText
      ? [
          { name: { contains: searchText, mode: "insensitive" } },
          { phone: { contains: searchText, mode: "insensitive" } },
          { upiDisplayName: { contains: searchText, mode: "insensitive" } },
          { fssaiRegisteredName: { contains: searchText, mode: "insensitive" } },
          ...(roleKey === "seller"
            ? [
                {
                  listings: {
                    some: {
                      catalogType: { not: "PLAN" },
                      name: {
                        contains: searchText,
                        mode: "insensitive",
                      },
                    },
                  },
                },
              ]
            : []),
        ]
      : null;

    const where = {
      ...(roleKey === "seller"
        ? { role: { in: ["seller", "super_admin"] } }
        : roleKey
          ? { role: roleKey }
          : {}),
      ...(societyId && { societyId: String(societyId) }),
      ...(searchOr && { OR: searchOr }),
    };

    const [users, total] = await Promise.all([
      prisma.user.findMany({
        where,
        include: { society: true, flat: true },
        orderBy: { createdAt: "desc" },
        skip,
        take,
      }),
      prisma.user.count({ where }),
    ]);

    res.json({ users, total, page: parseInt(page, 10), limit: take });
  })
);

// PATCH /admin/users/:id
router.patch(
  "/users/:id",
  asyncHandler(async (req, res) => {
    const { role, suspended } = req.body;
    const data = {};

    if (role !== undefined) {
      const validRoles = ["buyer", "seller", "admin"];
      if (!validRoles.includes(role)) {
        return res.status(400).json({
          error: "Invalid role. Must be one of: buyer, seller, admin",
        });
      }
      if (req.user.role !== "super_admin") {
        return res.status(403).json({ error: "Super admin access required" });
      }
      const target = await prisma.user.findUnique({
        where: { id: req.params.id },
        select: { role: true },
      });
      if (!target) {
        return res.status(404).json({ error: "User not found" });
      }
      if (target.role === "super_admin") {
        return res.status(400).json({ error: "Cannot change a super admin role" });
      }
      data.role = role;
    }

    if (suspended !== undefined) {
      data.suspended = Boolean(suspended);
    }

    if (
      req.user.role !== "super_admin" &&
      sellerRequestedSlugChange(req.body)
    ) {
      return res.status(403).json({
        error: "Kitchen link can only be changed by super admin",
      });
    }

    try {
      Object.assign(
        data,
        await parseStorefrontWrite(req.body, {
          partial: true,
          includeSlug: req.user.role === "super_admin",
        })
      );
    } catch (error) {
      if (error.statusCode) {
        return res.status(error.statusCode).json({ error: error.message });
      }
      throw error;
    }

    if (Object.keys(data).length === 0) {
      return res.status(400).json({ error: "No valid fields to update" });
    }

    const user = await prisma.user.update({
      where: { id: req.params.id },
      data,
      include: { society: true, flat: true },
    });

    await prisma.auditLog.create({
      data: {
        adminId: req.user.id,
        action: "update_user",
        target: req.params.id,
        details: JSON.stringify(data),
      },
    });

    res.json(user);
  })
);

// GET /admin/societies
router.get(
  "/societies",
  asyncHandler(async (req, res) => {
    const cityKey = await resolveAdminCityKey(req.query);
    const societyIds = cityKey
      ? await societyIdsForCityKey(prisma, cityKey)
      : null;
    const societies = await prisma.society.findMany({
      where: societyRecordWhere(societyIds),
      include: {
        _count: {
          select: {
            users: true,
            listings: { where: { catalogType: { not: "PLAN" } } },
            orders: true,
          },
        },
      },
      orderBy: { name: "asc" },
    });

    const result = societies.map((s) => {
      const { _count, ...rest } = s;
      return {
        ...rest,
        membersCount: _count.users,
        listingsCount: _count.listings,
        ordersCount: _count.orders,
      };
    });

    res.json(result);
  })
);

// POST /admin/societies
router.post(
  "/societies",
  asyncHandler(async (req, res) => {
    const { name, city, inviteCode, address, state, pincode } = req.body;

    if (!name || !city || !inviteCode) {
      return res.status(400).json({ error: "name, city, and inviteCode are required" });
    }

    const society = await prisma.society.create({
      data: { name, city, inviteCode, address, state, pincode },
    });

    await prisma.auditLog.create({
      data: {
        adminId: req.user.id,
        action: "create_society",
        target: society.id,
        details: JSON.stringify({ name, city }),
      },
    });

    res.status(201).json(society);
  })
);

// PATCH /admin/societies/:id
router.patch(
  "/societies/:id",
  asyncHandler(async (req, res) => {
    const { name, city, inviteCode, address, state, pincode, status } = req.body;

    const data = {
      ...(name !== undefined && { name }),
      ...(city !== undefined && { city }),
      ...(inviteCode !== undefined && { inviteCode }),
      ...(address !== undefined && { address }),
      ...(state !== undefined && { state }),
      ...(pincode !== undefined && { pincode }),
      ...(status !== undefined && { status }),
    };

    if (Object.keys(data).length === 0) {
      return res.status(400).json({ error: "No valid fields to update" });
    }

    const society = await prisma.society.update({
      where: { id: req.params.id },
      data,
    });

    await prisma.auditLog.create({
      data: {
        adminId: req.user.id,
        action: "update_society",
        target: req.params.id,
        details: JSON.stringify(data),
      },
    });

    res.json(society);
  })
);

// POST /admin/societies/:id/regenerate-code
router.post(
  "/societies/:id/regenerate-code",
  asyncHandler(async (req, res) => {
    const chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
    let newCode = "";
    for (let i = 0; i < 8; i++) {
      newCode += chars.charAt(Math.floor(Math.random() * chars.length));
    }

    const society = await prisma.society.update({
      where: { id: req.params.id },
      data: { inviteCode: newCode },
    });

    await prisma.auditLog.create({
      data: {
        adminId: req.user.id,
        action: "regenerate_invite_code",
        target: req.params.id,
        details: JSON.stringify({ newCode }),
      },
    });

    res.json({ inviteCode: newCode, society });
  })
);

// GET /admin/listings
router.get(
  "/listings",
  asyncHandler(async (req, res) => {
    const { search, societyId, sellerId, status, page = 1, limit = 50 } = req.query;
    const take = parseInt(limit, 10);
    const skip = (parseInt(page, 10) - 1) * take;

    const cityKey = await resolveAdminCityKey(req.query);
    const citySocietyIds = cityKey
      ? await societyIdsForCityKey(prisma, cityKey)
      : null;

    const requestedCatalog = req.query.catalogType
      ? String(req.query.catalogType).trim().toUpperCase()
      : "";
    const catalogFilter = ["PLAN", "REGULAR", "PREORDER"].includes(requestedCatalog)
      ? { catalogType: requestedCatalog }
      : { catalogType: { not: "PLAN" } };
    const where = {
      ...mergeSocietyIdQuery(societyId, citySocietyIds),
      ...catalogFilter,
      ...(sellerId && { sellerId: String(sellerId) }),
      ...(status && { status: String(status) }),
      ...(search && {
        name: { contains: String(search), mode: "insensitive" },
      }),
    };

    const [listings, total] = await Promise.all([
      prisma.listing.findMany({
        where,
        include: { seller: { select: { id: true, name: true, phone: true } }, society: true },
        orderBy: { createdAt: "desc" },
        skip,
        take,
      }),
      prisma.listing.count({ where }),
    ]);

    res.json({ listings, total, page: parseInt(page, 10), limit: take });
  })
);

// PATCH /admin/listings/:id
router.patch(
  "/listings/:id",
  asyncHandler(async (req, res) => {
    const { status, featured } = req.body;

    const data = {
      ...(status !== undefined && { status }),
      ...(featured !== undefined && { featured: Boolean(featured) }),
    };

    if (Object.keys(data).length === 0) {
      return res.status(400).json({ error: "No valid fields to update" });
    }

    const listing = await prisma.listing.update({
      where: { id: req.params.id },
      data,
      include: { seller: { select: { id: true, name: true, phone: true } } },
    });

    await prisma.auditLog.create({
      data: {
        adminId: req.user.id,
        action: "update_listing",
        target: req.params.id,
        details: JSON.stringify(data),
      },
    });

    res.json(listing);
  })
);

// GET /admin/orders
router.get(
  "/orders",
  asyncHandler(async (req, res) => {
    const { societyId, sellerId, buyerId, status, dateFrom, dateTo, page = 1, limit = 50 } = req.query;
    const take = parseInt(limit, 10);
    const skip = (parseInt(page, 10) - 1) * take;

    const cityKey = await resolveAdminCityKey(req.query);
    const citySocietyIds = cityKey
      ? await societyIdsForCityKey(prisma, cityKey)
      : null;

    const where = {
      ...mergeSocietyIdQuery(societyId, citySocietyIds),
      ...(buyerId && { buyerId: String(buyerId) }),
      ...(status && { status: String(status) }),
      ...(sellerId && {
        items: { some: { listing: { sellerId: String(sellerId) } } },
      }),
      ...((dateFrom || dateTo) && {
        createdAt: {
          ...(dateFrom && { gte: new Date(dateFrom) }),
          ...(dateTo && { lte: new Date(dateTo) }),
        },
      }),
    };

    const [orders, total] = await Promise.all([
      prisma.order.findMany({
        where,
        include: {
          buyer: { select: { id: true, name: true, phone: true } },
          items: {
            include: {
              listing: {
                select: {
                  id: true,
                  name: true,
                  sellerId: true,
                  seller: { select: { id: true, name: true, phone: true } },
                },
              },
            },
          },
        },
        orderBy: { createdAt: "desc" },
        skip,
        take,
      }),
      prisma.order.count({ where }),
    ]);

    res.json({ orders, total, page: parseInt(page, 10), limit: take });
  })
);

// GET /admin/orders/:id — buyer, seller, and address drill-down
router.get(
  "/orders/:id",
  asyncHandler(async (req, res) => {
    const order = await getAdminOrderDetail(prisma, req.params.id);
    if (!order) {
      return res.status(404).json({ error: "Order not found" });
    }
    res.json(order);
  })
);

// GET /admin/reviews
router.get(
  "/reviews",
  asyncHandler(async (req, res) => {
    const { listingId, page = 1, limit = 50 } = req.query;
    const take = parseInt(limit, 10);
    const skip = (parseInt(page, 10) - 1) * take;

    const cityKey = await resolveAdminCityKey(req.query);
    const citySocietyIds = cityKey
      ? await societyIdsForCityKey(prisma, cityKey)
      : null;

    const where = {
      ...(listingId && { listingId: String(listingId) }),
      ...reviewCityWhere(citySocietyIds),
    };

    const [reviews, total] = await Promise.all([
      prisma.review.findMany({
        where,
        include: {
          reviewer: { select: { id: true, name: true, phone: true } },
          listing: { select: { id: true, name: true } },
        },
        orderBy: { createdAt: "desc" },
        skip,
        take,
      }),
      prisma.review.count({ where }),
    ]);

    res.json({ reviews, total, page: parseInt(page, 10), limit: take });
  })
);

// PATCH /admin/reviews/:id
router.patch(
  "/reviews/:id",
  asyncHandler(async (req, res) => {
    const { hidden } = req.body;

    if (hidden === undefined) {
      return res.status(400).json({ error: "hidden field is required" });
    }

    const review = await prisma.review.update({
      where: { id: req.params.id },
      data: { hidden: Boolean(hidden) },
      include: {
        reviewer: { select: { id: true, name: true } },
        listing: { select: { id: true, name: true } },
      },
    });

    await prisma.auditLog.create({
      data: {
        adminId: req.user.id,
        action: "update_review",
        target: req.params.id,
        details: JSON.stringify({ hidden: Boolean(hidden) }),
      },
    });

    res.json(review);
  })
);

// GET /admin/payments
router.get(
  "/payments",
  asyncHandler(async (req, res) => {
    const { status, societyId, page = 1, limit = 50 } = req.query;
    const take = parseInt(limit, 10);
    const skip = (parseInt(page, 10) - 1) * take;

    const where = {
      ...(status && { paymentStatus: String(status) }),
      ...(societyId && { societyId: String(societyId) }),
    };

    const [orders, total] = await Promise.all([
      prisma.order.findMany({
        where,
        select: {
          id: true,
          orderNumber: true,
          total: true,
          paymentMethod: true,
          paymentStatus: true,
          buyerMarkedPaidAt: true,
          sellerConfirmedPaidAt: true,
          upiTransactionRef: true,
          createdAt: true,
          buyer: { select: { id: true, name: true, phone: true } },
          society: { select: { id: true, name: true } },
        },
        orderBy: { createdAt: "desc" },
        skip,
        take,
      }),
      prisma.order.count({ where }),
    ]);

    res.json({ orders, total, page: parseInt(page, 10), limit: take });
  })
);

// GET /admin/audit-log
router.get(
  "/audit-log",
  asyncHandler(async (req, res) => {
    const { page = 1, limit = 50, adminId } = req.query;
    const take = parseInt(limit, 10);
    const skip = (parseInt(page, 10) - 1) * take;

    const where = {
      ...(adminId && { adminId: String(adminId) }),
    };

    const [logs, total] = await Promise.all([
      prisma.auditLog.findMany({
        where,
        include: { admin: { select: { id: true, name: true } } },
        orderBy: { createdAt: "desc" },
        skip,
        take,
      }),
      prisma.auditLog.count({ where }),
    ]);

    res.json({ logs, total, page: parseInt(page, 10), limit: take });
  })
);

// GET /admin/search
router.get(
  "/search",
  asyncHandler(async (req, res) => {
    const { q } = req.query;

    if (!q || !String(q).trim()) {
      return res.status(400).json({ error: "q query param is required" });
    }

    const term = String(q).trim();

    const [users, listings, orders, societies] = await Promise.all([
      prisma.user.findMany({
        where: {
          OR: [
            { name: { contains: term, mode: "insensitive" } },
            { phone: { contains: term, mode: "insensitive" } },
          ],
        },
        select: { id: true, name: true, phone: true, role: true },
        take: 10,
      }),
      prisma.listing.findMany({
        where: {
          catalogType: { not: "PLAN" },
          name: { contains: term, mode: "insensitive" },
        },
        select: { id: true, name: true, status: true, sellerId: true },
        take: 10,
      }),
      prisma.order.findMany({
        where: { orderNumber: { contains: term, mode: "insensitive" } },
        select: { id: true, orderNumber: true, status: true, total: true },
        take: 10,
      }),
      prisma.society.findMany({
        where: { name: { contains: term, mode: "insensitive" } },
        select: { id: true, name: true, city: true },
        take: 10,
      }),
    ]);

    res.json({ users, listings, orders, societies });
  })
);

router.get(
  "/payment-splits",
  asyncHandler(async (_req, res) => {
    const orders = await prisma.order.findMany({
      where: {
        paymentProvider: "cashfree",
        paymentStatus: "paid",
        splitStatus: { in: ["pending", "failed"] },
      },
      orderBy: { updatedAt: "desc" },
      take: 50,
      include: {
        items: {
          include: {
            listing: {
              include: {
                seller: {
                  select: {
                    name: true,
                    payoutProfile: { select: { vendorStatus: true } },
                  },
                },
              },
            },
          },
        },
      },
    });
    res.json({
      splits: orders.map((order) => {
        const seller = order.items[0] && order.items[0].listing.seller;
        return {
          orderId: order.id,
          orderNumber: order.orderNumber,
          total: order.total,
          communityFee: order.communityFee,
          sellerShare: sellerShareAmount(order),
          splitStatus: order.splitStatus,
          splitError: order.splitError,
          sellerName: (seller && seller.name) || null,
          vendorStatus:
            (seller && seller.payoutProfile && seller.payoutProfile.vendorStatus) ||
            null,
          updatedAt: order.updatedAt,
        };
      }),
    });
  })
);

// GET /admin/settings — optional ?cityKey= for platform fee override context
router.get(
  "/settings",
  asyncHandler(async (req, res) => {
    const { getAdminPlatformFeePayload } = require("../lib/platformFee");
    const { getForceUpdateConfig } = require("../lib/appForceUpdate");
    const cityKey = await resolveAdminCityKey(req.query);
    const feePayload = await getAdminPlatformFeePayload(cityKey);
    const fssaiSellingRequirement = await isFssaiSellingRequirementEnabled();
    const whatsappOrderNotifications =
      await isWhatsAppOrderNotificationsEnabled();
    const paymentProvider = await getPaymentProvider();
    const delivery = await getDeliveryAdminPayload();
    const subscriptions = await getSubscriptionsAdminPayload();
    const forceUpdate = await getForceUpdateConfig({ bypassCache: true });
    res.json({
      ...feePayload,
      fssaiSellingRequirement,
      whatsappOrderNotifications,
      paymentProvider,
      ...delivery,
      ...subscriptions,
      minIosBuild: forceUpdate.minIosBuild,
      minAndroidBuild: forceUpdate.minAndroidBuild,
      iosUpdateUrl: forceUpdate.iosUpdateUrl,
      androidUpdateUrl: forceUpdate.androidUpdateUrl,
    });
  })
);

// PATCH /admin/settings
router.patch(
  "/settings",
  asyncHandler(async (req, res) => {
    const {
      setPlatformFee,
      setCityPlatformFeeOverride,
      clearCityPlatformFeeOverride,
      getAdminPlatformFeePayload,
    } = require("../lib/platformFee");
    const { setForceUpdateConfig, getForceUpdateConfig } = require(
      "../lib/appForceUpdate"
    );
    const {
      platformFee,
      fssaiSellingRequirement,
      whatsappOrderNotifications,
      paymentProvider,
      deliveryProvider,
      deliveryAllowlist,
      subscriptionsMode,
      subscriptionsAllowlist,
      minIosBuild,
      minAndroidBuild,
      iosUpdateUrl,
      androidUpdateUrl,
      useGlobalPlatformFee,
    } = req.body;

    const settingsCityKey = await resolveAdminCityKey(req.query);

    const updates = {};
    let whatsappOrderNotificationsPrevious;
    if (useGlobalPlatformFee === true && settingsCityKey) {
      await clearCityPlatformFeeOverride(settingsCityKey, req.query);
      updates.platformFeeClearedForCity = settingsCityKey;
    } else if (platformFee !== undefined && platformFee !== null) {
      if (settingsCityKey) {
        const row = await setCityPlatformFeeOverride(
          settingsCityKey,
          platformFee,
          req.query
        );
        updates.platformFee = row.platformFee;
        updates.cityPlatformFeeOverride = row.platformFee;
      } else {
        updates.platformFee = await setPlatformFee(platformFee);
      }
    }
    if (fssaiSellingRequirement !== undefined) {
      updates.fssaiSellingRequirement = await setFssaiSellingRequirement(
        Boolean(fssaiSellingRequirement)
      );
    }
    if (whatsappOrderNotifications !== undefined) {
      whatsappOrderNotificationsPrevious =
        await isWhatsAppOrderNotificationsEnabled();
      updates.whatsappOrderNotifications = await setWhatsAppOrderNotifications(
        Boolean(whatsappOrderNotifications)
      );
    }
    if (paymentProvider !== undefined) {
      updates.paymentProvider = await setPaymentProvider(paymentProvider);
    }
    if (deliveryProvider !== undefined) {
      updates.deliveryProvider = await setDeliveryProvider(deliveryProvider);
    }
    if (deliveryAllowlist !== undefined) {
      const phones = await setDeliveryAllowlist(deliveryAllowlist);
      updates.deliveryAllowlistCount = phones.length;
    }
    if (subscriptionsMode !== undefined) {
      updates.subscriptionsMode = await setSubscriptionsMode(subscriptionsMode);
    }
    if (subscriptionsAllowlist !== undefined) {
      const phones = await setSubscriptionsAllowlist(subscriptionsAllowlist);
      updates.subscriptionsAllowlistCount = phones.length;
    }
    const forceUpdates = await setForceUpdateConfig({
      minIosBuild,
      minAndroidBuild,
      iosUpdateUrl,
      androidUpdateUrl,
    });
    if (forceUpdates) {
      updates.minIosBuild = forceUpdates.minIosBuild;
      updates.minAndroidBuild = forceUpdates.minAndroidBuild;
      updates.iosUpdateUrl = forceUpdates.iosUpdateUrl;
      updates.androidUpdateUrl = forceUpdates.androidUpdateUrl;
    }
    if (!Object.keys(updates).length) {
      return res.status(400).json({ error: "Nothing to update" });
    }

    const whatsappOnly =
      Object.keys(updates).length === 1 &&
      Object.prototype.hasOwnProperty.call(
        updates,
        "whatsappOrderNotifications"
      );
    await prisma.auditLog.create({
      data: {
        adminId: req.user.id,
        action: whatsappOnly
          ? "UPDATE_WHATSAPP_ORDER_NOTIFICATIONS"
          : "UPDATE_ADMIN_SETTINGS",
        target: "settings",
        details: JSON.stringify({
          ...updates,
          ...(whatsappOrderNotificationsPrevious === undefined
            ? {}
            : {
                whatsappOrderNotificationsPrevious,
              }),
        }),
      },
    });

    const forceUpdate = await getForceUpdateConfig({ bypassCache: true });
    const feePayload = await getAdminPlatformFeePayload(settingsCityKey);
    res.json({
      ...feePayload,
      platformFee: updates.platformFee ?? feePayload.platformFee,
      fssaiSellingRequirement:
        updates.fssaiSellingRequirement ??
        (await isFssaiSellingRequirementEnabled()),
      whatsappOrderNotifications:
        updates.whatsappOrderNotifications ??
        (await isWhatsAppOrderNotificationsEnabled()),
      paymentProvider:
        updates.paymentProvider ?? (await getPaymentProvider()),
      ...(await getDeliveryAdminPayload()),
      ...(await getSubscriptionsAdminPayload()),
      minIosBuild: forceUpdate.minIosBuild,
      minAndroidBuild: forceUpdate.minAndroidBuild,
      iosUpdateUrl: forceUpdate.iosUpdateUrl,
      androidUpdateUrl: forceUpdate.androidUpdateUrl,
    });
  })
);

function displayNameFromCityKey(cityKey, provided) {
  if (typeof provided === "string" && provided.trim()) return provided.trim();
  if (!cityKey) return cityKey;
  return cityKey.charAt(0).toUpperCase() + cityKey.slice(1);
}

// GET /admin/city-reach-configs
router.get(
  "/city-reach-configs",
  asyncHandler(async (_req, res) => {
    const configs = await prisma.cityReachConfig.findMany({
      orderBy: { cityKey: "asc" },
    });
    res.json(configs);
  })
);

// PUT /admin/city-reach-configs/:cityKey
router.put(
  "/city-reach-configs/:cityKey",
  asyncHandler(async (req, res) => {
    const cityKey = canonicalCityKey(req.params.cityKey);
    if (!cityKey) {
      return res.status(400).json({ error: "cityKey is required" });
    }

    const { nearbyRadiusKm, extendedRadiusKm, maxSellerRadiusKm } = validateCityReachRadii(
      req.body || {}
    );
    const existing = await prisma.cityReachConfig.findUnique({ where: { cityKey } });
    const displayName = displayNameFromCityKey(cityKey, req.body && req.body.displayName);

    const config = await prisma.cityReachConfig.upsert({
      where: { cityKey },
      update: { displayName, nearbyRadiusKm, extendedRadiusKm, maxSellerRadiusKm },
      create: {
        cityKey,
        displayName,
        nearbyRadiusKm,
        extendedRadiusKm,
        maxSellerRadiusKm,
      },
    });

    await prisma.auditLog.create({
      data: {
        adminId: req.user.id,
        action: existing ? "UPDATE_CITY_REACH_CONFIG" : "CREATE_CITY_REACH_CONFIG",
        target: cityKey,
        details: JSON.stringify({
          cityKey,
          displayName,
          nearbyRadiusKm,
          extendedRadiusKm,
          maxSellerRadiusKm,
        }),
      },
    });

    res.json(config);
  })
);

// GET /admin/serving-cities — view for console admins, changes are super-admin only
router.get(
  "/serving-cities",
  asyncHandler(async (_req, res) => {
    const config = await refreshServingCities({ bypassCache: true });
    res.json(listServingCityRows(config));
  })
);

// PUT /admin/serving-cities — super admin (non-GET is blocked for console admins)
router.put(
  "/serving-cities",
  asyncHandler(async (req, res) => {
    const config = await saveActiveCityKeys(req.body && req.body.activeCityKeys);
    const rows = listServingCityRows(config);
    await prisma.auditLog.create({
      data: {
        adminId: req.user.id,
        action: "UPDATE_SERVING_CITIES",
        target: "serving_cities",
        details: JSON.stringify({
          activeCityKeys: rows.filter((row) => row.active).map((row) => row.cityKey),
        }),
      },
    });
    res.json(rows);
  })
);

router.get(
  "/issues",
  asyncHandler(async (req, res) => {
    const cityKey = await resolveAdminCityKey(req.query);
    const societyIds = cityKey
      ? await societyIdsForCityKey(prisma, cityKey)
      : null;
    const issues = await listAdminIssues(req.query.status, { societyIds });
    res.json({ issues });
  })
);

router.get(
  "/issues/:id",
  asyncHandler(async (req, res) => {
    const issue = await getAdminIssue(req.params.id);
    res.json(issue);
  })
);

router.patch(
  "/issues/:id",
  asyncHandler(async (req, res) => {
    const issue = await updateAdminIssue(req.params.id, req.body, req.user);
    res.json(issue);
  })
);

router.get(
  "/reports/coupon-seller-payouts",
  asyncHandler(async (req, res) => {
    const report = await listCouponSellerPayouts({
      dateFrom: req.query.dateFrom,
      dateTo: req.query.dateTo,
      sellerId: req.query.sellerId,
    });
    res.json(report);
  })
);

router.post(
  "/coupons",
  asyncHandler(async (req, res) => {
    const coupon = await createCoupon(req.body);
    res.status(201).json(coupon);
  })
);

router.get(
  "/coupons",
  asyncHandler(async (req, res) => {
    const cityKey = await resolveAdminCityKey(req.query);
    const societyIds = cityKey
      ? await societyIdsForCityKey(prisma, cityKey)
      : null;
    const coupons = await listCoupons({ societyIds });
    res.json({ coupons });
  })
);

router.get(
  "/coupons/:id",
  asyncHandler(async (req, res) => {
    const coupon = await getCoupon(req.params.id);
    res.json(coupon);
  })
);

router.patch(
  "/coupons/:id",
  asyncHandler(async (req, res) => {
    const coupon = await updateCoupon(req.params.id, req.body);
    res.json(coupon);
  })
);

router.post(
  "/coupons/:id/pause",
  asyncHandler(async (req, res) => {
    const coupon = await setCouponStatus(req.params.id, "PAUSED");
    res.json(coupon);
  })
);

router.post(
  "/coupons/:id/activate",
  asyncHandler(async (req, res) => {
    const coupon = await setCouponStatus(req.params.id, "ACTIVE");
    res.json(coupon);
  })
);

router.put(
  "/coupons/:id/eligible-users",
  asyncHandler(async (req, res) => {
    const coupon = await assignEligibleUsers(req.params.id, req.body && req.body.userIds);
    res.json(coupon);
  })
);

router.put(
  "/coupons/:id/eligible-societies",
  asyncHandler(async (req, res) => {
    const coupon = await assignEligibleSocieties(req.params.id, req.body && req.body.societyIds);
    res.json(coupon);
  })
);

// GET /admin/marketing-push — weekly broadcast status
router.get(
  "/marketing-push",
  asyncHandler(async (_req, res) => {
    const status = await getMarketingPushStatus();
    res.json(status);
  })
);

// POST /admin/marketing-push — send once-per-week broadcast (super admin)
router.post(
  "/marketing-push",
  asyncHandler(async (req, res) => {
    try {
      const result = await sendMarketingPush({
        title: req.body?.title,
        body: req.body?.body,
        adminId: req.user.id,
      });
      res.json(result);
    } catch (err) {
      const status = err.status || 500;
      if (status >= 500) throw err;
      return res.status(status).json({
        error: err.message || "Failed to send marketing push",
        ...(err.nextAllowedAt ? { nextAllowedAt: err.nextAllowedAt } : {}),
      });
    }
  })
);

module.exports = router;
