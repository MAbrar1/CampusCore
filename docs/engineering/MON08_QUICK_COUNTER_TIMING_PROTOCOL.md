# MON-08 quick counter human timing protocol

## Purpose

Close the MON-08 acceptance item: **“Counter flow measured under ten seconds in a usability test.”**

The automated keyboard-only widget test (`QUICK_COUNTER_TIMING_MS` in `apps/campuscore/test/fees/quick_collect_timing_test.dart`) is a regression guard only. It is not a human usability trial and must not be cited as closing this item.

## Participants and setup

- Recruit at least **5 school cashiers or accountants** who have not used this screen before.
- Use one branch with at least 3 seeded students, each with a pending balance and known admission number.
- Use a normal desktop window on the target hardware. Keep the same mouse, keyboard and screen size for all participants.
- Give the participant one practice run, then one timed run. Do not coach during the timed run.
- Record the screen with an external timer, or use a stopwatch started by the facilitator.

## Timed task

Start when the participant is on the Quick Collect screen and the facilitator says “go”. The participant completes the receipt using the keyboard only:

1. Press **F** to focus search.
2. Type the student name or admission number.
3. Press **Enter** to pick the student.
4. Choose the exact full-balance chip (or the written target amount).
5. Enter the cash tendered amount.
6. Press **Enter** to collect.

Stop the timer when the saved receipt confirmation is visible. Record the elapsed time in milliseconds or seconds with one decimal place.

## Pass rule

The acceptance item passes only when:

- at least **4 of the 5** timed runs finish under **10.0 seconds**, and
- each of those runs needs **no help** and no correction of a wrong student or amount, and
- every failed run and every help request is recorded.

If the pass rule is not met, keep the item open and report the observed issues.

## Record sheet

| Participant | Role | Completed? | Help or errors | Time (s) | Notes |
|---|---|---|---|---|---|
| P1 | Cashier | | | | |
| P2 | Accountant | | | | |
| P3 | Cashier | | | | |
| P4 | Accountant | | | | |
| P5 | Cashier | | | | |

Record the date, build/version, device, median, slowest time and pass/fail result in `docs/engineering/VERIFICATION.md`, `STATUS.md` and `PROGRESS.md`. Do not mark the MON-08 acceptance checkbox as done before this trial has run.
