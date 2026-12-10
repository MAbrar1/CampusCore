.PHONY: verify go db design catalogue idcard prototype pdf clean-check
verify: go db design catalogue idcard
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
