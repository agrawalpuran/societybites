/// Last known answer for whether this kitchen may offer meal plans.
/// Add Listing paints from this so the card does not wait on another
/// `GET /meal-plans/mine` round trip.
class MealPlanAccess {
  static bool canCreate = false;

  static void remember(Map<String, dynamic> json) {
    canCreate = json['canCreate'] == true;
  }
}
