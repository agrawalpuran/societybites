/// Public store listings and the one link a phone QR opens.
const societyEatsSiteUrl = 'https://www.societyeats.com';

const playStoreListingUrl =
    'https://play.google.com/store/apps/details?id=com.puran.societybites';

const appStoreListingUrl =
    'https://apps.apple.com/in/app/societybites/id6807229918';

/// Android opens Play. iPhone and iPad open the App Store. Other devices
/// stay on the site. The split is a Vercel redirect in `vercel.json`.
const getTheAppUrl = '$societyEatsSiteUrl/get';

final Uri playStoreListingUri = Uri.parse(playStoreListingUrl);
final Uri appStoreListingUri = Uri.parse(appStoreListingUrl);
final Uri getTheAppUri = Uri.parse(getTheAppUrl);
