PROG8C ?= prog8c
TASS ?= 64tass
PERL ?= perl
X16NET ?= /opt/x16net

.PHONY: all catalog x16files clean
all: PETSGI-X16.PRG x16net.bin

loader.prg: loader.p8 $(X16NET)/prog8/x16net.p8
	$(PROG8C) -target cx16 -srcdirs $(X16NET)/prog8 loader.p8

PETSGI-X16.PRG: bootstrap.asm loader.prg
	$(TASS) -o $@ bootstrap.asm

x16net.bin: $(X16NET)/bin/x16net.bin
	cp $< $@

catalog: .catalog/PETSGI-X16.PRG x16net.bin

.catalog/PETSGI-X16.PRG: bootstrap.asm loader.p8 configure-loader.pl $(X16NET)/prog8/x16net.p8
	mkdir -p .catalog
	$(PERL) configure-loader.pl catalog loader.p8 > .catalog/loader.p8
	cp bootstrap.asm .catalog/
	cd .catalog && $(PROG8C) -target cx16 -srcdirs "$(abspath $(X16NET))/prog8" loader.p8
	cd .catalog && $(TASS) -o PETSGI-X16.PRG bootstrap.asm

x16files: .x16files/PETSGI-X16FILES.PRG x16net.bin

.x16files/PETSGI-X16FILES.PRG: bootstrap.asm loader.p8 configure-loader.pl $(X16NET)/prog8/x16net.p8
	mkdir -p .x16files
	$(PERL) configure-loader.pl x16files loader.p8 > .x16files/loader.p8
	cp bootstrap.asm .x16files/
	cd .x16files && $(PROG8C) -target cx16 -srcdirs "$(abspath $(X16NET))/prog8" loader.p8
	cd .x16files && $(TASS) -o PETSGI-X16FILES.PRG bootstrap.asm

clean:
	rm -rf .catalog .x16files .readers
	rm -f loader.prg loader.asm loader.vice-mon-list PETSGI-X16.PRG x16net.bin

.PHONY: readers
readers: .readers/wikipedia/PETSGI-WIKIPEDIA.PRG .readers/pod/PERLDOC.PRG .readers/readings/PETSGI-READINGS.PRG x16net.bin

define reader_build
.readers/$(1)/$(2).PRG: bootstrap.asm loader.p8 configure-loader.pl $$(X16NET)/prog8/x16net.p8
	mkdir -p $$(@D)
	$$(PERL) configure-loader.pl $(1) loader.p8 > $$(@D)/loader.p8
	cp bootstrap.asm $$(@D)/
	cd $$(@D) && $$(PROG8C) -target cx16 -srcdirs "$$(abspath $$(X16NET))/prog8" loader.p8
	cd $$(@D) && $$(TASS) -o $$(@F) bootstrap.asm
endef
$(eval $(call reader_build,wikipedia,PETSGI-WIKIPEDIA))
$(eval $(call reader_build,pod,PERLDOC))
$(eval $(call reader_build,readings,PETSGI-READINGS))

.PHONY: files
files: .readers/conference/PETSGI-FILES.PRG x16net.bin
$(eval $(call reader_build,conference,PETSGI-FILES))

.PHONY: christmas
christmas: .readers/christmas/PETSGI-CHRISTMAS.PRG x16net.bin
.readers/christmas/PETSGI-CHRISTMAS.PRG: bootstrap.asm loader.p8 configure-loader.pl Makefile $(X16NET)/prog8/x16net.p8
	mkdir -p $(@D)
	$(PERL) configure-loader.pl christmas loader.p8 > $(@D)/loader.p8
	cp bootstrap.asm $(@D)/
	cd $(@D) && $(PROG8C) -target cx16 -srcdirs "$(abspath $(X16NET))/prog8" loader.p8
	cd $(@D) && $(TASS) -o $(@F) bootstrap.asm

.PHONY: santa
santa: .readers/santa/PETSGI-SANTA.PRG x16net.bin
.readers/santa/PETSGI-SANTA.PRG: bootstrap.asm loader.p8 configure-loader.pl Makefile $(X16NET)/prog8/x16net.p8
	mkdir -p $(@D)
	$(PERL) configure-loader.pl santa loader.p8 > $(@D)/loader.p8
	cp bootstrap.asm $(@D)/
	cd $(@D) && $(PROG8C) -target cx16 -srcdirs "$(abspath $(X16NET))/prog8" loader.p8
	cd $(@D) && $(TASS) -o $(@F) bootstrap.asm

.PHONY: talk
talk: .readers/talk/PETSGI-TALK.PRG x16net.bin
$(eval $(call reader_build,talk,PETSGI-TALK))

.PHONY: guestbook
guestbook: .readers/guestbook/PETSGI-GUESTBOOK.PRG x16net.bin
$(eval $(call reader_build,guestbook,PETSGI-GUESTBOOK))

.PHONY: launchers
launchers: all catalog x16files readers files christmas santa talk guestbook
