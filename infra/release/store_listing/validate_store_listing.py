#!/usr/bin/env python3
"""Validate the AP-08 store-listing readiness pack.

This checks text limits, English/Urdu parity, version history, privacy-label
inputs derived from the data map, release-note placeholders and the
Apple/Google review checklist. It contains no personal data and does not submit
anything to a store.
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import re
import sys
from pathlib import Path
from typing import Any

DEFAULT_ROOT = Path(__file__).resolve().parent
REQUIRED_FILES = (
    "store_listing.json",
    "version_history.json",
    "privacy_data_map.json",
    "shot_list.json",
    "screenshot_shot_list.md",
    "release_notes_template.md",
    "review_checklist.md",
    "README.md",
)
PLACEHOLDERS = (
    "{{version}}",
    "{{date}}",
    "{{parent_changes}}",
    "{{summary}}",
    "{{fixes}}",
    "{{known_issues}}",
    "{{parent_changes_ur}}",
    "{{summary_ur}}",
    "{{fixes_ur}}",
    "{{known_issues_ur}}",
)
CHECKLIST_TERMS = (
    "Apple App Store",
    "Google Play",
    "privacy_data_map.json",
    "screenshots",
    "preview video",
    "review test account",
    "content rating",
    "Data safety",
    "deletion",
    "release_notes_template.md",
    "screenshot_shot_list.md",
    "white-label",
)
PLACEHOLDER_MARKERS = ("{{", "}}", "TODO", "TBD", "Lorem ipsum")
URDU_SCRIPT = re.compile(r"[\u0600-\u06ff]")
ENGLISH_LETTERS = re.compile(r"[A-Za-z]")
SEMVER = re.compile(r"^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$")


def load_json(path: Path) -> Any:
    with path.open("r", encoding="utf-8") as handle:
        return json.load(handle)


def privacy_label_inputs(data_map: dict[str, Any]) -> dict[str, list[dict[str, Any]]]:
    """Build store privacy-label inputs from the collected data-map categories."""
    apple: list[dict[str, Any]] = []
    google: list[dict[str, Any]] = []
    for category in data_map.get("categories", []):
        if not isinstance(category, dict) or not category.get("collected"):
            continue
        apple_inputs = category.get("appleInputs", {})
        google_inputs = category.get("googleInputs", {})
        apple.append(
            {
                "sourceCategory": category.get("id"),
                "name": category.get("name"),
                "dataTypes": list(category.get("dataTypes", [])),
                "categories": list(apple_inputs.get("categories", [])),
                "purposes": list(apple_inputs.get("purposes", [])),
                "linkedToUser": bool(category.get("linkedToUser")),
                "usedForTracking": bool(category.get("usedForTracking")),
                "optional": bool(category.get("optional")),
            }
        )
        google.append(
            {
                "sourceCategory": category.get("id"),
                "name": category.get("name"),
                "dataTypes": list(category.get("dataTypes", [])),
                "categories": list(google_inputs.get("categories", [])),
                "purposes": list(google_inputs.get("purposes", [])),
                "sharedWithThirdParties": bool(
                    category.get("sharedWithThirdParties")
                ),
                "encryptedInTransit": bool(category.get("encryptedInTransit")),
                "deletionPath": category.get("deletionPath"),
                "optional": bool(category.get("optional")),
            }
        )
    return {"apple": apple, "google": google}


def _nonempty_string(value: Any) -> bool:
    return isinstance(value, str) and bool(value.strip())


def _validate_listing(root: Path, errors: list[str]) -> None:
    path = root / "store_listing.json"
    try:
        data = load_json(path)
    except (OSError, ValueError) as error:
        errors.append(f"store_listing.json: cannot read JSON: {error}")
        return
    if not isinstance(data, dict):
        errors.append("store_listing.json: top level must be an object")
        return
    locales = data.get("requiredLocales", [])
    if not isinstance(locales, list) or sorted(locales) != ["en", "ur"]:
        errors.append("store_listing.json: requiredLocales must be en and ur")
    limits = data.get("limits", {})
    if not isinstance(limits, dict):
        errors.append("store_listing.json: limits must be an object")
        limits = {}
    title_limit = int(limits.get("title", 30))
    short_limit = int(limits.get("shortDescription", 80))
    full_limit = int(limits.get("fullDescription", 4000))
    listings = data.get("listings", {})
    if not isinstance(listings, dict):
        errors.append("store_listing.json: listings must be an object")
        listings = {}
    for locale in ("en", "ur"):
        entry = listings.get(locale)
        if not isinstance(entry, dict):
            errors.append(f"store_listing.json: missing locale {locale!r}")
            continue
        for field, limit in (
            ("title", title_limit),
            ("shortDescription", short_limit),
            ("fullDescription", full_limit),
        ):
            value = entry.get(field)
            if not _nonempty_string(value):
                errors.append(f"store_listing.json: {locale}.{field} is empty")
                continue
            if len(value) > limit:
                errors.append(
                    f"store_listing.json: {locale}.{field} is {len(value)} characters; limit is {limit}"
                )
            for marker in PLACEHOLDER_MARKERS:
                if marker in value:
                    errors.append(
                        f"store_listing.json: {locale}.{field} contains placeholder marker {marker!r}"
                    )
        title = entry.get("title", "")
        if isinstance(title, str):
            if locale == "en" and not ENGLISH_LETTERS.search(title):
                errors.append("store_listing.json: en.title has no English letters")
            if locale == "ur" and not URDU_SCRIPT.search(title):
                errors.append("store_listing.json: ur.title has no Urdu script")
        full = entry.get("fullDescription", "")
        if isinstance(full, str) and len(full.strip()) < 80:
            errors.append(
                f"store_listing.json: {locale}.fullDescription is too short to review"
            )
    english = listings.get("en", {})
    urdu = listings.get("ur", {})
    if isinstance(english, dict) and isinstance(urdu, dict):
        if english.get("title") == urdu.get("title"):
            errors.append("store_listing.json: Urdu title must not copy English")
    white_label = data.get("whiteLabel", {})
    if not isinstance(white_label, dict) or white_label.get("supported") is not True:
        errors.append("store_listing.json: whiteLabel.supported must be true")
    elif not _nonempty_string(white_label.get("note")):
        errors.append("store_listing.json: whiteLabel.note is empty")


def _validate_version_history(root: Path, errors: list[str]) -> None:
    path = root / "version_history.json"
    try:
        data = load_json(path)
    except (OSError, ValueError) as error:
        errors.append(f"version_history.json: cannot read JSON: {error}")
        return
    if not isinstance(data, dict):
        errors.append("version_history.json: top level must be an object")
        return
    if data.get("schemaVersion") != 1:
        errors.append("version_history.json: schemaVersion must be 1")
    if not _nonempty_string(data.get("app")):
        errors.append("version_history.json: app is empty")
    entries = data.get("entries")
    if not isinstance(entries, list) or not entries:
        errors.append("version_history.json: entries must be a non-empty list")
        return
    seen_versions: set[str] = set()
    previous_date: str | None = None
    for index, entry in enumerate(entries):
        prefix = f"version_history.json: entries[{index}]"
        if not isinstance(entry, dict):
            errors.append(f"{prefix} must be an object")
            continue
        version = entry.get("version")
        if not _nonempty_string(version):
            errors.append(f"{prefix} is missing version")
        elif not SEMVER.fullmatch(version):
            errors.append(f"{prefix} version must be a semantic version")
        elif version in seen_versions:
            errors.append(f"{prefix} repeats version {version!r}")
        else:
            seen_versions.add(version)
        date = entry.get("date")
        valid_date = False
        if _nonempty_string(date):
            try:
                dt.date.fromisoformat(date)
                valid_date = True
            except ValueError:
                pass
        if not valid_date:
            errors.append(f"{prefix} date must be an ISO date (YYYY-MM-DD)")
        else:
            if previous_date is not None and date > previous_date:
                errors.append(
                    "version_history.json: entries must be newest first by date"
                )
            previous_date = date
        if entry.get("status") not in ("planned", "released"):
            errors.append(f"{prefix} status must be planned or released")
        for field in ("summaryEn", "summaryUr"):
            summary = entry.get(field)
            if not _nonempty_string(summary):
                errors.append(f"{prefix} is missing {field}")
                continue
            for marker in PLACEHOLDER_MARKERS:
                if marker in summary:
                    errors.append(
                        f"{prefix} {field} contains placeholder marker {marker!r}"
                    )
            if field == "summaryEn" and not ENGLISH_LETTERS.search(summary):
                errors.append(f"{prefix} summaryEn has no English letters")
            if field == "summaryUr" and not URDU_SCRIPT.search(summary):
                errors.append(f"{prefix} summaryUr has no Urdu script")
        if (
            _nonempty_string(entry.get("summaryEn"))
            and entry.get("summaryEn") == entry.get("summaryUr")
        ):
            errors.append(f"{prefix} summaryUr must not copy summaryEn")


def _validate_privacy_map(root: Path, errors: list[str]) -> None:
    path = root / "privacy_data_map.json"
    try:
        data = load_json(path)
    except (OSError, ValueError) as error:
        errors.append(f"privacy_data_map.json: cannot read JSON: {error}")
        return
    if not isinstance(data, dict):
        errors.append("privacy_data_map.json: top level must be an object")
        return
    if not _nonempty_string(data.get("reviewNote")):
        errors.append("privacy_data_map.json: reviewNote is empty")
    categories = data.get("categories")
    if not isinstance(categories, list) or not categories:
        errors.append("privacy_data_map.json: categories must be a non-empty list")
        return
    seen: set[str] = set()
    for index, category in enumerate(categories):
        prefix = f"privacy_data_map.json: category[{index}]"
        if not isinstance(category, dict):
            errors.append(f"{prefix} must be an object")
            continue
        category_id = category.get("id")
        if not _nonempty_string(category_id):
            errors.append(f"{prefix} is missing id")
        elif category_id in seen:
            errors.append(f"{prefix} repeats id {category_id!r}")
        else:
            seen.add(category_id)
        for field in ("name", "purpose", "deletionPath"):
            if not _nonempty_string(category.get(field)):
                errors.append(f"{prefix} is missing {field}")
        data_types = category.get("dataTypes")
        if (
            not isinstance(data_types, list)
            or not data_types
            or not all(_nonempty_string(item) for item in data_types)
        ):
            errors.append(f"{prefix} needs non-empty dataTypes")
        for field in (
            "collected",
            "optional",
            "linkedToUser",
            "usedForTracking",
            "sharedWithThirdParties",
            "encryptedInTransit",
        ):
            if not isinstance(category.get(field), bool):
                errors.append(f"{prefix} needs boolean {field}")
        if category.get("usedForTracking") is True:
            errors.append(f"{prefix} must not enable cross-app tracking")
        if category.get("collected") is True and category.get("encryptedInTransit") is not True:
            errors.append(f"{prefix} must encrypt collected data in transit")
        for store, key in (("Apple", "appleInputs"), ("Google", "googleInputs")):
            inputs = category.get(key)
            if not isinstance(inputs, dict):
                errors.append(f"{prefix} is missing {key}")
                continue
            for field in ("categories", "purposes"):
                values = inputs.get(field)
                if (
                    not isinstance(values, list)
                    or not values
                    or not all(_nonempty_string(item) for item in values)
                ):
                    errors.append(f"{prefix} {store} {field} must be a non-empty list")
            purposes = " ".join(str(item) for item in inputs.get("purposes", []))
            lowered = purposes.lower()
            if any(word in lowered for word in ("advert", "marketing", "tracking")):
                errors.append(f"{prefix} {store} purposes must not include advertising or tracking")


def _validate_release_template(root: Path, errors: list[str]) -> None:
    path = root / "release_notes_template.md"
    try:
        text = path.read_text(encoding="utf-8")
    except OSError as error:
        errors.append(f"release_notes_template.md: cannot read: {error}")
        return
    for placeholder in PLACEHOLDERS:
        if placeholder not in text:
            errors.append(
                f"release_notes_template.md: missing placeholder {placeholder}"
            )
    if "## English" not in text or "## اردو" not in text:
        errors.append("release_notes_template.md: needs English and Urdu sections")


def _validate_checklist(root: Path, errors: list[str]) -> None:
    path = root / "review_checklist.md"
    try:
        text = path.read_text(encoding="utf-8")
    except OSError as error:
        errors.append(f"review_checklist.md: cannot read: {error}")
        return
    lowered = text.lower()
    for term in CHECKLIST_TERMS:
        if term.lower() not in lowered:
            errors.append(f"review_checklist.md: missing required term {term!r}")
    checkbox_count = len(re.findall(r"^- \[ \] ", text, flags=re.MULTILINE))
    if checkbox_count < 10:
        errors.append(
            "review_checklist.md: needs at least 10 unchecked review items"
        )
    for heading in ("## Apple App Store review", "## Google Play review"):
        marker = text.find(heading)
        if marker < 0:
            errors.append(f"review_checklist.md: missing section {heading!r}")
            continue
        next_heading = text.find("\n## ", marker + len(heading))
        section = text[marker : next_heading if next_heading >= 0 else len(text)]
        if "- [ ] " not in section:
            errors.append(f"review_checklist.md: {heading} has no checklist items")


def _validate_shot_list(root: Path, errors: list[str]) -> None:
    path = root / "shot_list.json"
    try:
        data = load_json(path)
    except (OSError, ValueError) as error:
        errors.append(f"shot_list.json: cannot read JSON: {error}")
        return
    if not isinstance(data, dict):
        errors.append("shot_list.json: top level must be an object")
        return
    if data.get("syntheticOnly") is not True:
        errors.append("shot_list.json: syntheticOnly must be true")
    if data.get("realDataAllowed") is not False:
        errors.append("shot_list.json: realDataAllowed must be false")
    dataset = data.get("syntheticDataset")
    fixture_id = ""
    if not isinstance(dataset, dict):
        errors.append("shot_list.json: syntheticDataset must be an object")
    else:
        fixture_id = str(dataset.get("id", "")).strip()
        if not fixture_id:
            errors.append("shot_list.json: syntheticDataset.id is empty")
        required = (
            "schoolName",
            "branchName",
            "studentName",
            "admissionNumber",
            "guardianName",
            "contact",
            "receiptReference",
            "note",
        )
        for field in required:
            if not _nonempty_string(dataset.get(field)):
                errors.append(
                    f"shot_list.json: syntheticDataset.{field} is empty"
                )
        for field in ("schoolName", "studentName", "guardianName"):
            value = dataset.get(field)
            if isinstance(value, str) and not value.startswith("Demo "):
                errors.append(
                    f"shot_list.json: syntheticDataset.{field} must start with 'Demo '"
                )
        for field in ("admissionNumber", "receiptReference"):
            value = dataset.get(field)
            if isinstance(value, str) and not value.startswith("DEMO-"):
                errors.append(
                    f"shot_list.json: syntheticDataset.{field} must start with 'DEMO-'"
                )
        contact = dataset.get("contact")
        if isinstance(contact, str) and ".invalid" not in contact:
            errors.append(
                "shot_list.json: syntheticDataset.contact must use a .invalid address"
            )

    shot_ids: list[str] = []
    screenshots = data.get("screenshots")
    if not isinstance(screenshots, list) or len(screenshots) < 4:
        errors.append("shot_list.json: screenshots must list at least 4 shots")
    else:
        seen: set[str] = set()
        locales: set[str] = set()
        for index, shot in enumerate(screenshots):
            prefix = f"shot_list.json: screenshots[{index}]"
            if not isinstance(shot, dict):
                errors.append(f"{prefix} must be an object")
                continue
            shot_id = shot.get("id")
            if not _nonempty_string(shot_id):
                errors.append(f"{prefix} is missing id")
            elif shot_id in seen:
                errors.append(f"{prefix} repeats id {shot_id!r}")
            else:
                seen.add(shot_id)
                shot_ids.append(shot_id)
            for field in ("title", "screen"):
                if not _nonempty_string(shot.get(field)):
                    errors.append(f"{prefix} is missing {field}")
            locale = shot.get("locale")
            if locale not in ("en", "ur"):
                errors.append(f"{prefix} locale must be en or ur")
            else:
                locales.add(locale)
            if shot.get("orientation") not in ("landscape", "portrait"):
                errors.append(f"{prefix} orientation must be landscape or portrait")
            if shot.get("data") != "synthetic":
                errors.append(f"{prefix} must use synthetic data only")
            if shot.get("fixtureId") != fixture_id:
                errors.append(
                    f"{prefix} must reference synthetic dataset {fixture_id!r}"
                )
        if locales != {"en", "ur"}:
            errors.append(
                "shot_list.json: screenshots need both English and Urdu shots"
            )

    video = data.get("previewVideo")
    if not isinstance(video, dict):
        errors.append("shot_list.json: previewVideo must be an object")
    else:
        max_duration = video.get("maxDurationSeconds")
        if not isinstance(max_duration, (int, float)) or max_duration > 30:
            errors.append(
                "shot_list.json: previewVideo.maxDurationSeconds must be 30 or less"
            )
            max_duration = 30
        shots = video.get("shots")
        if not isinstance(shots, list) or len(shots) < 3:
            errors.append(
                "shot_list.json: previewVideo.shots must list at least 3 shots"
            )
        else:
            orders: set[int] = set()
            total_seconds = 0.0
            for index, shot in enumerate(shots):
                prefix = f"shot_list.json: previewVideo.shots[{index}]"
                if not isinstance(shot, dict):
                    errors.append(f"{prefix} must be an object")
                    continue
                shot_id = shot.get("id")
                if not _nonempty_string(shot_id):
                    errors.append(f"{prefix} is missing id")
                else:
                    if shot_id in shot_ids:
                        errors.append(f"{prefix} repeats id {shot_id!r}")
                    shot_ids.append(shot_id)
                order = shot.get("order")
                if not isinstance(order, int) or order < 1:
                    errors.append(f"{prefix} order must be a positive integer")
                elif order in orders:
                    errors.append(f"{prefix} repeats order {order}")
                else:
                    orders.add(order)
                duration = shot.get("durationSeconds")
                if not isinstance(duration, (int, float)) or duration <= 0:
                    errors.append(f"{prefix} durationSeconds must be positive")
                else:
                    total_seconds += duration
                for field in ("captionEn", "captionUr", "screen"):
                    if not _nonempty_string(shot.get(field)):
                        errors.append(f"{prefix} is missing {field}")
                caption_ur = shot.get("captionUr")
                if isinstance(caption_ur, str) and not URDU_SCRIPT.search(caption_ur):
                    errors.append(f"{prefix} captionUr has no Urdu script")
                if shot.get("locale") not in ("en", "ur"):
                    errors.append(f"{prefix} locale must be en or ur")
                if shot.get("data") != "synthetic":
                    errors.append(f"{prefix} must use synthetic data only")
                if shot.get("fixtureId") != fixture_id:
                    errors.append(
                        f"{prefix} must reference synthetic dataset {fixture_id!r}"
                    )
            if total_seconds > max_duration:
                errors.append(
                    "shot_list.json: previewVideo shots exceed maxDurationSeconds"
                )

    markdown_path = root / "screenshot_shot_list.md"
    try:
        markdown = markdown_path.read_text(encoding="utf-8")
    except OSError as error:
        errors.append(f"screenshot_shot_list.md: cannot read: {error}")
        return
    if "synthetic" not in markdown.lower():
        errors.append("screenshot_shot_list.md: must state the synthetic-data rule")
    for shot_id in shot_ids:
        pattern = rf"(?m)^- \[ \] {re.escape(shot_id)}(?:\s|$)"
        if not re.search(pattern, markdown):
            errors.append(
                f"screenshot_shot_list.md: missing unchecked item for {shot_id!r}"
            )


def validate(root: Path) -> list[str]:
    """Return all readiness errors for the pack at *root*. Empty means ready."""
    errors: list[str] = []
    for filename in REQUIRED_FILES:
        if not (root / filename).is_file():
            errors.append(f"missing required file: {filename}")
    _validate_listing(root, errors)
    _validate_version_history(root, errors)
    _validate_privacy_map(root, errors)
    _validate_shot_list(root, errors)
    _validate_release_template(root, errors)
    _validate_checklist(root, errors)
    return errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "root",
        nargs="?",
        default=str(DEFAULT_ROOT),
        help="store listing pack directory",
    )
    parser.add_argument(
        "--privacy-summary",
        action="store_true",
        help="print Apple and Google privacy-label inputs as JSON",
    )
    args = parser.parse_args(argv)
    root = Path(args.root)
    if args.privacy_summary:
        try:
            data = load_json(root / "privacy_data_map.json")
        except (OSError, ValueError) as error:
            print(f"ERROR: cannot read privacy data map: {error}", file=sys.stderr)
            return 2
        if not isinstance(data, dict):
            print("ERROR: privacy data map must be an object", file=sys.stderr)
            return 2
        print(json.dumps(privacy_label_inputs(data), ensure_ascii=False, indent=2))
        return 0
    errors = validate(root)
    if errors:
        for error in errors:
            print(f"ERROR: {error}", file=sys.stderr)
        return 1
    print(f"Store listing readiness checks passed: {root}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
