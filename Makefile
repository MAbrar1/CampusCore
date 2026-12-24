.PHONY: verify go db design catalogue idcard prototype pdf flutter-test sqlcipher-probe clean-check
verify: go db design catalogue idcard
# Use the repository pin (Flutter 3.50.0) when it is staged in .fvm; never downgrade a
# package to run tests on an older SDK.
FLUTTER ?= $(firstword $(wildcard $(CURDIR)/.fvm/flutter_sdk/bin/flutter) $(shell command -v flutter))
flutter-test:
	cd packages/sync_client && "$(FLUTTER)" test --concurrency=1
	cd apps/campuscore && "$(FLUTTER)" test --concurrency=1
# Proves the live workspace is SQLCipher-encrypted and rejects a wrong key.
# Runs on Linux because Windows Smart App Control blocks the downloaded DLL here.
sqlcipher-probe:
	docker run --rm -v "$(CURDIR):/src" -w /src/packages/sync_client/tool/sqlcipher_probe \
		dart:stable sh -c "dart pub get && dart run bin/probe.dart"
go:
	cd server && go vet ./... && go test ./... -race
db:
	database/tests/run.sh
design:
	python3 tools/build_tokens.py && python3 tools/build_icons.py && python3 tools/build_brand.py
catalogue:
	python3 tools/validate_crosscheck.py
	python3 tools/validate_catalogue.py && python3 tools/build_catalogue_docs.py
idcard:
	cd packages/id_card_engine && npm test
prototype:
	python3 tools/build_prototype.py && python3 tools/shots_proto.py console,tenant,dashboard,students,fees,attendance,parent,parent-ur,teacher,idstudio,sync,branding,modules,release,copilot,cashier,handover,finance,setup,reports,security
pdf:
	python3 tools/build_pdfs.py
