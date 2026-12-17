# CarPlay navigation entitlement — application checklist

CarPlay navigation apps need the **CarPlay Navigation** entitlement
(`com.apple.developer.carplay-maps`), which Apple grants per developer team. **Approval is not
guaranteed**, and nothing in this repository can obtain it on your behalf.

## Status in this repo

- [x] `App/Resources/AstroRumayh.entitlements` declares `com.apple.developer.carplay-maps`.
- [x] Info.plist scene manifest declares:
  - `CPTemplateApplicationSceneSessionRoleApplication` → `CarPlaySceneDelegate` (`CPTemplateApplicationScene`)
  - `CPTemplateApplicationDashboardSceneSessionRoleApplication` → `CarPlayDashboardSceneDelegate`
  - `CPSupportsDashboardNavigationScene = YES`
- [x] Uses only supported template APIs: `CPMapTemplate`, `CPMapButton`, `CPBarButton`, `CPTrip`,
  `CPRouteChoice`, `CPNavigationSession`, `CPManeuver`, `CPTravelEstimates`, `CPNavigationAlert`,
  `CPSearchTemplate`, `CPListTemplate`, `CPDashboardController`/`CPDashboardButton`.
- [x] Base view draws only the map, in the `CPWindow` (no controls drawn in the base view).
- [x] Audio session uses `.voicePrompt` mode for guidance.
- [x] Background modes: `location`, `audio`.
- [ ] **Entitlement request submitted** → https://developer.apple.com/contact/carplay/ (your team's Account Holder).
- [ ] After approval: regenerate the provisioning profile with the CarPlay Maps capability and enable signing.

## What to prepare for the request

1. A description of the app as a **turn-by-turn navigation** app for drivers (Riyadh first,
   worldwide-capable), its data sources (OpenStreetMap, Valhalla routing) and voice guidance in
   Arabic and English.
2. The **bundle identifier** you will ship (`RM_BUNDLE_ID`).
3. Confirmation that the CarPlay experience uses only Apple templates for interaction, has no
   gameplay elements, and follows the CarPlay Developer Guide for navigation apps. Make this
   explicit, because the product's theme is game-inspired: no missions, scores, speeding challenges
   or distracting animation in the car.
4. Screenshots or a screen recording from the **Xcode CarPlay Simulator** (I/O → External
   Displays → CarPlay) showing map, trip preview, guidance card, search and alerts.

## Until the entitlement is granted

- Builds for the iOS Simulator run the CarPlay scene in the CarPlay Simulator window without
  device signing. That is how to develop and screenshot.
- Signed device builds must **remove the entitlement** (or the profile won't match). Keep a copy of
  the entitlements file without the CarPlay key for interim TestFlight builds, or add a
  `Testing-NoCarPlay` configuration that points `CODE_SIGN_ENTITLEMENTS` at it.

## Template constraints that shape the UX (by design)

- No keyboard while driving: `CPSearchTemplate` restrictions are enforced by the system.
- List depth and item counts are capped (`CPListTemplate.maximumItemCount`), and the app respects
  the cap.
- The game-style Index sidebar, custom panels and pause-menu-like screens are **iPhone-only**.
  CarPlay offers Search and Places (saved places plus quick categories) through templates instead.
