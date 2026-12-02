BASE := $(shell sed -e '/^\#+RFC_NAME:/!d;s/\#+RFC_NAME: *\(.*\)/\1/' $(ORG))
VERSION := $(shell sed -e '/^\#+RFC_VERSION:/!d;s/\#+RFC_VERSION: *\([0-9]*\)/\1/' $(ORG))
VERSION_NOZERO := $(shell echo "$(VERSION)" | sed -e 's/^0*//')
NEXT_VERSION := $(shell printf "%02d" "$$(($(VERSION_NOZERO) + 1))")
PREV_VERSION := $(shell printf "%02d" "$$(($(VERSION_NOZERO) - 1))")
SBASE := $(patsubst draft-%,%,$(BASE))
#DTYPE := $(word 2,$(subst -, ,$(BASE)))
PBRANCH ?= publish-$(SBASE)-$(VERSION)
PBASE := publish/$(BASE)-$(VERSION)
VBASE := draft/$(BASE)-$(VERSION)
LBASE := draft/$(BASE)-latest
SHELL := /bin/bash
# older repos may set to master.  set it in you Makefile
MAIN_BRANCH ?= main
PUSH_TO_REMOTE ?= origin

# If you have docker you can avoid having to install anything by leaving this.
ifeq ($(CIRCLECI),)
export DOCKRUN ?= docker run --user $(shell id -u) --network=host -v $$(pwd):/work labn/org-rfc
endif
EMACSCMD := $(DOCKRUN) emacs -Q --batch --debug-init \
    --eval '(setq-default indent-tabs-mode nil)' \
    --eval '(setq org-confirm-babel-evaluate nil)' \
    -l ./ox-rfc.el \
    --eval '(setq ox-rfc-ref-rfc-url-directory "https://bib.ietf.org/public/rfc/bibxml/")' \
    --eval '(setq ox-rfc-ref-draft-url-directory "https://bib.ietf.org/public/rfc/bibxml-ids/")'

all: $(LBASE).xml $(LBASE).txt $(LBASE).html # $(LBASE).pdf

clean:
	rm -f $(BASE).xml $(BASE)-*.{txt,html,pdf} $(LBASE).*

git-clean-check:
	@echo Checking for git clean status
	@STATUS="$$(git status -s)"; [[ -z "$$STATUS" ]] || echo "$$STATUS"

push_to_remote:
ifeq ($(strip $(PUSH_TO_REMOTE)),)
		@echo "PUSH_TO_REMOTE is not set. Skipping git push."
else
		git push $(PUSH_TO_REMOTE) $(PBRANCH)
		git push $(PUSH_TO_REMOTE) -f --tags
endif

.PHONY: main-branch-check
main-branch-check:
	@git rev-parse --verify $(MAIN_BRANCH) >/dev/null 2>&1 || { echo "Branch '$(MAIN_BRANCH)' does not exist. Exiting."; exit 1; }

.PHONY: publish
publish: main-branch-check git-clean-check $(VBASE).xml $(VBASE).txt $(VBASE).html
	if [ -f $(PBASE).xml ]; then echo "$(PBASE).xml already present, increment version?"; exit 1; fi
	@mkdir -p publish
	cp $(VBASE).xml $(VBASE).txt $(VBASE).html publish
	git checkout -b $(PBRANCH)
	git tag -m "yank.mk: publish-$(SBASE)-$(VERSION)" bp-$(PBRANCH)
	git add $(PBASE).xml $(PBASE).txt $(PBASE).html
	git commit -m "yank.mk: publish-$(SBASE)-$(VERSION)"
	git tag -m "yank.mk: published-$(SBASE)-$(VERSION)" published-$(SBASE)-$(VERSION)
	$(MAKE) PBRANCH=$(PBRANCH) push_to_remote
	git checkout $(MAIN_BRANCH)
	git merge --ff-only $(PBRANCH)
	sed -i -e 's/\#+RFC_VERSION: *\([0-9]*\)/\#+RFC_VERSION: $(NEXT_VERSION)/' $(ORG)
	git commit -am "yank.mk: new version -$(NEXT_VERSION) post-publish $(SBASE)-$(VERSION)"
	$(MAKE) PBRANCH=$(MAIN_BRANCH) push_to_remote

#republish:
#	sed -i -e 's/\#+RFC_VERSION: *\([0-9]*\)/\#+RFC_VERSION: $(PREV_VERSION)/' $(ORG)
#	cp $(VBASE).xml $(VBASE).txt $(VBASE).html publish
#	git add $(PBASE).xml $(PBASE).txt $(PBASE).html
#	git commit -m "publish-$(SBASE)-$(VERSION)-update"
#	git tag -a -f -m "yank.mk publish-$(SBASE)-$(VERSION) update" publish-$(SBASE)-$(VERSION)
#	sed -i -e 's/\#+RFC_VERSION: *\([0-9]*\)/\#+RFC_VERSION: $(VERSION)/' $(ORG)

BIBXML_CACHE  ?= /tmp/.ox-rfc-ref-cache
BIBXML_STAMP  := $(BIBXML_CACHE)/.$(BASE)-ok
BIBXML_RFCS   := $(shell grep -oE '\[\[RFC[0-9]+\]\]' $(ORG) | sed -E 's/\[\[RFC([0-9]+)\]\]/\1/' | sort -u | tr '\n' ' ')
BIBXML_IDS    := $(shell grep -oE '\[\[I-D\.[^]]+\]\]' $(ORG) | sed -E 's/\[\[I-D\.([^]]+)\]\]/\1/' | sort -u | tr '\n' ' ')

$(BIBXML_STAMP):
	@mkdir -p $(BIBXML_CACHE)
	@for rfc in $(BIBXML_RFCS); do \
		f=$(BIBXML_CACHE)/reference.RFC.$$rfc.xml; \
		if [ ! -s $$f ] || head -1 $$f | grep -qi '<html\|<!doctype'; then \
			echo "  Fetching RFC$$rfc..."; \
			curl -sSf https://bib.ietf.org/public/rfc/bibxml/reference.RFC.$$rfc.xml -o $$f; \
		fi; \
	done
	@for id in $(BIBXML_IDS); do \
		f=$(BIBXML_CACHE)/reference.I-D.$$id.xml; \
		if [ ! -s $$f ] || head -1 $$f | grep -qi '<html\|<!doctype'; then \
			echo "  Fetching I-D.$$id..."; \
			curl -sSf https://bib.ietf.org/public/rfc/bibxml-ids/reference.I-D.$$id.xml -o $$f || true; \
		fi; \
	done
	@touch $(BIBXML_STAMP)

.PHONY: bibxml-cache
bibxml-cache: $(BIBXML_STAMP)

draft:
	mkdir -p draft

$(VBASE).xml: $(ORG) ox-rfc.el $(BIBXML_STAMP) test
	mkdir -p draft
	$(EMACSCMD) $< -f ox-rfc-export-to-xml
	mv $(BASE).xml $@

%-$(VERSION).txt: %-$(VERSION).xml
	$(DOCKRUN) xml2rfc --cache /tmp --text $< > $@

%-$(VERSION).html: %-$(VERSION).xml
	$(DOCKRUN) xml2rfc --cache /tmp --html $< > $@

%-$(VERSION).pdf: %-$(VERSION).xml
	$(DOCKRUN) xml2rfc --cache /tmp --pdf $< > $@

$(LBASE).%: $(VBASE).%
	cp $< $@

# ------------
# Verification
# ------------

idnits: $(VBASE).txt
	if [ ! -e idnits ]; then curl -fLo idnits 'https://raw.githubusercontent.com/ietf-tools/idnits/main/idnits'; chmod 755 idnits; fi
	./idnits --verbose $<

.PHONY: iddiff
iddiff: $(VBASE).txt
	@mkdir -p draft
	@pubversion="$$(curl -s https://datatracker.ietf.org/api/v1/doc/document/$(BASE)/ | sed -n 's/.*"rev": "\([0-9]*\)".*/\1/p')"; \
	if [ -z "$$pubversion" ]; then echo "Could not determine last published version of $(BASE) on datatracker"; exit 1; fi; \
	echo "Comparing editor's copy -$(VERSION) against published -$$pubversion"; \
	curl -fLo draft/$(BASE)-$$pubversion-published.txt https://www.ietf.org/archive/id/$(BASE)-$$pubversion.txt; \
	iddiff draft/$(BASE)-$$pubversion-published.txt $(VBASE).txt > draft/$(BASE)-diff-from-$$pubversion.html; \
	echo "Diff written to draft/$(BASE)-diff-from-$$pubversion.html"

# -----
# Tools
# -----

ox-rfc.el:
	curl -fLO 'https://raw.githubusercontent.com/choppsv1/org-rfc-export/master/ox-rfc.el'

run-test: $(ORG) ox-rfc.el
	$(EMACSCMD) $< -f ox-rfc-run-test-blocks 2>&1

test: $(ORG) ox-rfc.el
	@echo Testing $<
	@result="$$($(EMACSCMD) $< -f ox-rfc-run-test-blocks 2>&1)"; \
	if [ -n "$$(echo \"$$result\"|grep FAIL)" ]; then \
		grep RESULT <<< "$$result" || true; \
		exit 1; \
	else \
		grep RESULT <<< "$$result" || true; \
	fi;
