# Shift switches per society

Owner request and decisions, 30 Nov 2026.

This note is shared by three projects: the backend (`sudhamrtam_backend`), the staff/owner app (`sudhamrtam_staff_app`) and the customer app (`sudhamrtam_customer_app`). Each project builds only its own part.

## What the owner wants

Sudhamrtam can switch the milk delivery shifts (Early morning, Morning, Evening) on or off for each society. The first case is **Praneeth Pranav Flora**: it gets Morning and Evening today and should become Morning only, step by step.

Decisions:

1. **Per society.** Each society on Sudhamrtam's list has its own three switches. Independent houses, and societies a customer typed in themselves (not on the list), use their **delivery area's** switches.
2. **All on by default.** A new society or area has every shift on. Nothing changes for anyone until the owner switches a shift off.
3. **Hidden, not greyed out.** A customer setting up a plan never sees a switched-off shift.
4. **Existing plans are kept.** A customer who already gets a shift keeps getting it after it is switched off. They may change its quantity, days or dates, pause it or stop it. Once they stop it, they cannot add it back.
5. **The server decides.** Older customer apps will still show every shift, so the server refuses new plans for a switched-off shift. It does not rely on the app.

## Shift names

These are the same names the server already uses for milk plans: `early_morning`, `morning`, `evening`.

## Backend

### Store the switches

- On each society (Sudhamrtam's list), store the shifts that are on. The default is all three.
- On each delivery area, store the same, also defaulting to all three. It applies to independent houses and to typed-in societies in that area.
- At least one shift must stay on. If the owner tries to switch off the last one, refuse it.

### Send them to the customer app

Add a `shifts` list to the two lists the customer app already downloads. A missing `shifts` means all three are on, so old servers and new apps work together.

`GET /v1/areas`:

```json
{ "areas": [ { "id": "...", "name": "Nizampet", "shifts": ["early_morning", "morning", "evening"] } ] }
```

`GET /v1/areas/{id}/societies`:

```json
{ "societies": [ { "id": "...", "name": "Praneeth Pranav Flora", "address_line1": "...", "city": "...", "state": "...", "postal_code": "...", "shifts": ["early_morning", "morning"] } ] }
```

List the shifts in delivery order: early morning, morning, evening.

### Refuse new plans for a switched-off shift (`POST /v1/milk-plans/changes`)

Which switches apply: plans do not name an address. Use the address the server already delivers this customer's milk to. If it has a society from Sudhamrtam's list, use that society's switches. Otherwise use its delivery area's switches.

For each plan in `saves`, for each shift in its `shifts`:

- If the shift is **on**: accept it as today.
- If the shift is **off** and the plan already exists on the server with that shift **still active** (not stopped or cancelled): accept it. This is an existing customer keeping their shift, and quantity, days, dates and pausing may change.
- If the shift is **off** and the plan or the shift is new, or the shift was stopped earlier: refuse the whole request with **422**:

```json
{ "error": "SHIFT_NOT_OFFERED", "message": "Evening delivery is no longer offered at Praneeth Pranav Flora. Please choose another delivery time." }
```

The customer app shows `message` as it is, so write it for the customer and name the shift and the society or area.

Leave cancelling (`cancel_ids`) and stopping a shift as they are: they are always allowed.

Ignore `route_id` in plan shifts. A test build of the customer app sent it, and newer apps will stop sending it.

### Tests

- Defaults: new society and area have all three shifts, and the lists send them.
- Evening off at a society: a new plan with Evening gets 422 `SHIFT_NOT_OFFERED`; a new plan with Morning only is accepted.
- An existing Evening plan in that society: changing the quantity is accepted. Stopping Evening is accepted, and adding it back afterwards gets 422.
- An independent house in the area uses the area's switches, not a society's.
- Switching off the last shift is refused.

## Staff/owner app

- On each society, add three on/off switches: Early morning, Morning, Evening. Do the same on each delivery area, labelled for independent houses and unlisted societies.
- When switching a shift off, say what happens: "New customers in Praneeth Pranav Flora will not see Evening. The 12 customers who get Evening now keep it." (12 is an example: show the real number of active plans with that shift there, which the backend will need to provide.)
- Do not allow switching off the last shift.

## Customer app

- In the Milk Plan setup, look up the customer's delivery address: its society's `shifts` from `/v1/areas/{id}/societies`, or else its area's `shifts` from `/v1/areas`.
- Hide every shift that is off, unless this plan already has it active. An existing customer still sees their own Evening.
- If the server answers `SHIFT_NOT_OFFERED`, show its message and keep the customer's choices so they can pick another shift.
- If the lists cannot be read (offline, or an older server without `shifts`), show every shift. The server still refuses switched-off ones.
- Remove the unused `/v1/routes` client (`lib/services/route_api_client.dart`) and the `route_id` it added to plan shifts.

## Order of work

1. Backend: switches, the `shifts` lists and the 422 rule.
2. Staff/owner app: the switches.
3. Customer app: hide switched-off shifts. This part can be built and tested before the server is ready, because a missing `shifts` means everything is on.
