# Shift switches

Owner request and decisions, 30 Nov 2026.

This note is shared by the backend (`sudhamrtam_backend`), the staff app (`sudhamrtam_staff_app`) and the customer app (`sudhamrtam_customer_app`).

## What the owner wants

Sudhamrtam can switch the milk delivery shifts (Early morning, Morning, Evening) on or off. The first case is **Praneeth Pranav Flora**: it gets Morning and Evening today and should become Morning only, step by step.

The owner makes **each society or apartment complex its own delivery area** (live areas: Bachupally, Nizampet, Praneeth Pranav Flora). The societies or buildings inside it are listed under that area.

Decisions:

1. **The area switch is the main control.** It applies to everyone whose milk address is in that area: listed societies, typed-in societies and independent houses alike.
2. **A society can only switch more off.** A society on the area's list may turn off a shift for itself alone. It cannot switch on a shift its area has off.
3. **All on by default.** Every area and society starts with all three shifts on. At least one stays on.
4. **Hidden, not greyed out.** A customer setting up a plan never sees a switched-off shift.
5. **Existing plans are kept.** A customer who already gets a shift keeps it after it is switched off. They may change its quantity, days or dates, pause it, stop it or move it into another plan. Once they stop it, they cannot add it back.
6. **Staff may still add it.** The owner or a manager can add a switched-off shift for a customer from the staff app, as an exception. Only customers are refused.
7. **The server decides.** Older customer apps still show every shift, so the server refuses new customer plans for a switched-off shift.

Shift names in the API: `early_morning`, `morning`, `evening`, listed in that (delivery) order.

## Backend: done (migration 0075, commit 8b7c46c, not yet deployed)

- `service_areas.shifts` and `societies.shifts`: the shifts that are on (text array, default all three, never empty).
- Public lists (the customer app):
  - `GET /v1/areas`: each area has `shifts`.
  - `GET /v1/areas/{id}/societies`: each society has `shifts`.
- Rule (`src/milkPlans/shiftSwitches.ts`): the milk address is the default address, else the oldest. The shifts on there are the area's, minus any its society switched off; an independent house ignores its society. A customer's change that starts a switched-off shift is refused with **422**:

  ```json
  { "error": "SHIFT_NOT_OFFERED", "message": "Evening delivery is not available at Praneeth Pranav Flora. Please choose another delivery time." }
  ```

  The message names the area, or the society when only the society switched it off. A shift the customer already gets for that milk, in any open plan, is always accepted. Cancelling is always allowed.
- Staff (owner and managers):
  - `PUT /v1/staff/areas/{id}/shifts` `{"shifts": ["morning"]}` → `{"area": {id, name, shifts}}`. Empty or unknown shifts give 422 `INVALID_SHIFTS`; an unknown area gives 404.
  - `PATCH /v1/staff/societies/{id}` also takes `shifts`. An empty list gives 422 `INVALID_SOCIETY`.
  - `GET /v1/staff/societies` returns, besides `societies` and `typed`:
    - `areas`: each with `id`, `name`, `shifts`, `shift_customers`.
    - Each society also has `shifts` and `shift_customers`.
    - `shift_customers` is `{"early_morning": n, "morning": n, "evening": n}`: how many customers there get that shift now. They keep it when it is switched off. An area counts everyone in it.
- Tests: `test/shiftSwitches.test.ts`.

## Staff app: to do

- Where the owner manages areas and societies, show three on/off switches (Early morning, Morning, Evening):
  - For each **area**, titled so it is clear they apply to everyone there. This is the main control.
  - For each **society** under an area, as a smaller "only for this society" option.
- When switching a shift off, say what happens, using `shift_customers`: "New customers in Praneeth Pranav Flora will not see Evening. The 12 customers who get Evening now keep it."
- Do not allow switching off the last shift; the server also refuses it.
- Only the owner and managers see the switches.

## Customer app: done (1.0.28 plus the area-for-all update)

- `offeredMilkShifts` (`lib/features/milk_plan/offered_shifts.dart`) reads the milk address's area and society `shifts`; `shiftsOfferedAt` applies the same area ∩ society rule as the server.
- The Milk Plan setup screen hides switched-off shifts, keeps a shift the edited plan already has, and starts a new plan on an offered shift.
- Offline, an older server, or no area on the address: every shift shows, and the server still refuses switched-off ones.
- A `SHIFT_NOT_OFFERED` refusal shows the server's message, and the customer's choices stay on the screen.

## Order of going live

1. Push the backend (Hostinger redeploys and applies migration 0075). Nothing changes for customers yet: every shift is still on.
2. Build and send out the staff app with the switches.
3. Release the customer app with the area-for-all update.
4. The owner switches Evening off for Praneeth Pranav Flora.
