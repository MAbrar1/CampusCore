# CampusCore store review checklist

Use this checklist before every Apple App Store or Google Play submission. Do not tick an item until a person has checked the real build and console.

## Apple App Store review

- [ ] App privacy answers match `privacy_data_map.json` and the Apple inputs are reviewed by the school privacy owner.
- [ ] App Review notes name the authorised school staff audience and explain that student records are not public.
- [ ] A working review test account or demo workspace is supplied in App Review notes, with no real student data.
- [ ] Screenshots follow `screenshot_shot_list.md`, show the real app in English and Urdu, and match the submitted build.
- [ ] The preview video follows `screenshot_shot_list.md`, uses only synthetic school data, and shows the reviewed build.
- [ ] Age rating, category and content declarations match the school staff use case.
- [ ] Account or workspace deletion instructions are present and match the deletion path in the privacy data map.
- [ ] Release notes use `release_notes_template.md` and are written for parents and school staff.
- [ ] Export compliance answers are checked for the encryption used by the app and API transport.
- [ ] No school logo, student photo or personal data is used without written owner approval.

## Google Play review

- [ ] Data safety answers match `privacy_data_map.json` and the Google inputs are reviewed by the school privacy owner.
- [ ] The Data safety form states encryption in transit and the deletion path for each collected category.
- [ ] App access instructions give a working review test account or demo workspace, with no real student data.
- [ ] Store listing text matches `store_listing.json` in English and Urdu.
- [ ] Screenshots and the preview video follow `screenshot_shot_list.md` and show the real build with synthetic data only.
- [ ] Content rating questionnaire and target audience cover authorised school staff only.
- [ ] Account or workspace deletion requirements are met and the deletion path is reachable.
- [ ] Release notes use `release_notes_template.md` and are written for parents and school staff.
- [ ] Permissions and prominent-disclosure wording match camera, location, contacts and notification use.
- [ ] No school logo, student photo or personal data is used without written owner approval.

## Shared release evidence

- [ ] Version code and version name match the signed artefact evidence.
- [ ] Per-tenant white-label notes are approved before a tenant-branded listing is submitted.
- [ ] Privacy policy and support links in the store console open a live page.
- [ ] The signed build installs and opens on a clean device for the target store.
