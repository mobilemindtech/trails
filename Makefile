# trails - Tcl on Rails
#
#   make deps          clone the dependencies into $(DEPS_DIR)
#   make check-deps    check the required packages
#   make test          run the test suite (TEST=glob: some files)
#   make install       install into $(DESTDIR)$(LIBDIR)/trails, and the
#                      command trails into $(DESTDIR)$(BINDIR)
#   make uninstall     remove the installed package
#
# Variables:
#   TCLSH     tcl shell (default: tclsh)
#   LIBDIR    Tcl library directory (default: [info library] of TCLSH)
#   DESTDIR   staging root for packaging (default: empty)
#   DEPS_DIR  where deps clones the dependencies (default: .deps); its
#             packages come before TCLLIBPATH
#
# tjit (needed by tfast) is not cloned: it has native code to build, see
# https://github.com/mobilemindtech/tjit

TCLSH    ?= tclsh
LIBDIR   ?= $(shell echo 'puts [info library]' | $(TCLSH))
DESTDIR  ?=
DEPS_DIR ?= .deps
TEST     ?=
BINDIR   ?= /usr/local/bin

PACKAGE := trails
VERSION := $(shell sed -n 's/.*ifneeded trails \([0-9.]*\).*/\1/p' pkgIndex.tcl)
SOURCES := pkgIndex.tcl trails.tcl template_generator.tcl
DIRS    := auth bin configs controllers create csrf database i18n dev di domain filters html jobs lifecycle mail plugins services session cache assets pubsub pagination testing templates validation views
DOCS    := Readme.md $(wildcard LICENSE)

GITHUB := https://github.com/mobilemindtech
DEPS   := tfast tcldb tcl-sjson tcl-tools tcl-simple-templater

INSTALL_DIR := $(DESTDIR)$(LIBDIR)/$(PACKAGE)
# the dependencies of $(DEPS_DIR), then those next to trails (the .tcl of an app)
RUN := TCLLIBPATH="$(abspath $(DEPS_DIR)) $(abspath ..) $$TCLLIBPATH" $(TCLSH)

.PHONY: all help version deps update-deps clean-deps check-deps test install uninstall

all: help

help:
	@echo "$(PACKAGE) $(VERSION)"
	@echo ""
	@echo "Targets:"
	@echo "  deps         clone $(DEPS) into $(DEPS_DIR)"
	@echo "  update-deps  pull the dependencies in $(DEPS_DIR)"
	@echo "  clean-deps   remove $(DEPS_DIR)"
	@echo "  check-deps   check that the required Tcl packages are available"
	@echo "  test         run the test suite (TEST=html.test for some files)"
	@echo "  install      install into $(INSTALL_DIR) and $(BINDIR)/trails"
	@echo "  uninstall    remove $(INSTALL_DIR)"
	@echo "  version      print the package version"
	@echo ""
	@echo "Variables:"
	@echo "  TCLSH=$(TCLSH)"
	@echo "  LIBDIR=$(LIBDIR)"
	@echo "  DESTDIR=$(DESTDIR)"
	@echo "  DEPS_DIR=$(DEPS_DIR)"

version:
	@echo $(VERSION)

deps:
	@mkdir -p "$(DEPS_DIR)"
	@for d in $(DEPS); do \
	  if [ -d "$(DEPS_DIR)/$$d" ]; then echo "ok      $$d"; \
	  else git clone -q --depth 1 "$(GITHUB)/$$d.git" "$(DEPS_DIR)/$$d" && echo "cloned  $$d"; fi; \
	done

update-deps:
	@for d in $(DEPS); do \
	  if [ -d "$(DEPS_DIR)/$$d" ]; then git -C "$(DEPS_DIR)/$$d" pull -q --ff-only && echo "updated $$d"; fi; \
	done

clean-deps:
	rm -rf "$(DEPS_DIR)"

check-deps:
	@printf '%s\n' \
	  'set missing {}' \
	  'foreach p {TclOO Thread tjit tfast tcldb sjson tools SimpleTemplater logger yaml base32 base64 tdbc tcltest} {' \
	  '  if {[catch {package require $$p} v]} { lappend missing $$p; puts "missing $$p" } else { puts "ok      $$p $$v" }' \
	  '}' \
	  'foreach p {tdbc::sqlite3 tdbc::mysql tdbc::postgres} {' \
	  '  if {[catch {package require $$p} v]} { puts "absent  $$p (optional driver)" } else { puts "ok      $$p $$v" }' \
	  '}' \
	  'if {[catch {package require tjit; tjit::ffi::lib crypto_check {libcrypto.so.3 libcrypto.so libcrypto.3.dylib libcrypto.dylib libcrypto-3-x64.dll}} e]} { puts "absent  libcrypto (OpenSSL, needed by auth): $$e" } else { puts "ok      libcrypto" }' \
	  'if {[llength $$missing]} { puts stderr "missing required packages: $$missing"; exit 1 }' \
	  | $(RUN)

test:
	$(RUN) tests/all.tcl $(if $(TEST),-file "$(TEST)")

install:
	@test -n "$(LIBDIR)" || { echo "could not detect LIBDIR, set it: make install LIBDIR=..."; exit 1; }
	install -d "$(INSTALL_DIR)"
	install -m 644 $(SOURCES) $(DOCS) "$(INSTALL_DIR)"
	cp -R $(DIRS) "$(INSTALL_DIR)"
	install -d "$(DESTDIR)$(BINDIR)"
	printf '#!/bin/sh\nexec %s "%s" "$$@"\n' "$(TCLSH)" "$(LIBDIR)/$(PACKAGE)/bin/trails" > "$(DESTDIR)$(BINDIR)/trails"
	chmod 755 "$(DESTDIR)$(BINDIR)/trails"
	@echo "$(PACKAGE) $(VERSION) installed in $(INSTALL_DIR), the command in $(DESTDIR)$(BINDIR)/trails"

uninstall:
	@test -n "$(LIBDIR)" || { echo "could not detect LIBDIR, set it: make uninstall LIBDIR=..."; exit 1; }
	@if [ -f "$(INSTALL_DIR)/trails.tcl" ]; then \
	  rm -f $(addprefix "$(INSTALL_DIR)"/,$(SOURCES) Readme.md LICENSE); \
	  rm -rf $(addprefix "$(INSTALL_DIR)"/,$(DIRS)); \
	  rm -f "$(DESTDIR)$(BINDIR)/trails"; \
	  rmdir "$(INSTALL_DIR)" 2>/dev/null || echo "$(INSTALL_DIR) not empty, kept"; \
	  echo "$(PACKAGE) removed from $(INSTALL_DIR)"; \
	else \
	  echo "$(PACKAGE) is not installed in $(INSTALL_DIR)"; \
	fi
