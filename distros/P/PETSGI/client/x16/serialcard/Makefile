PROG8C ?= prog8c
TASS ?= 64tass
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

.catalog/PETSGI-X16.PRG: bootstrap.asm loader.p8 $(X16NET)/prog8/x16net.p8
	mkdir -p .catalog
	sed '/str default_url =/s/hello-world\.cgi/catalog.cgi/' loader.p8 > .catalog/loader.p8
	cp bootstrap.asm .catalog/
	cd .catalog && $(PROG8C) -target cx16 -srcdirs "$(abspath $(X16NET))/prog8" loader.p8
	cd .catalog && $(TASS) -o PETSGI-X16.PRG bootstrap.asm

x16files: .x16files/PETSGI-X16FILES.PRG x16net.bin

.x16files/PETSGI-X16FILES.PRG: bootstrap.asm loader.p8 $(X16NET)/prog8/x16net.p8
	mkdir -p .x16files
	sed '/str default_url =/s/hello-world\.cgi/x16files.cgi/' loader.p8 > .x16files/loader.p8
	cp bootstrap.asm .x16files/
	cd .x16files && $(PROG8C) -target cx16 -srcdirs "$(abspath $(X16NET))/prog8" loader.p8
	cd .x16files && $(TASS) -o PETSGI-X16FILES.PRG bootstrap.asm

clean:
	rm -rf .catalog .x16files .readers
	rm -f loader.prg loader.asm loader.vice-mon-list PETSGI-X16.PRG x16net.bin

.PHONY: readers
readers: .readers/wikipedia/PETSGI-WIKIPEDIA.PRG .readers/pod/PERLDOC.PRG .readers/readings/PETSGI-READINGS.PRG x16net.bin

define reader_build
.readers/$(1)/$(2).PRG: bootstrap.asm loader.p8 $$(X16NET)/prog8/x16net.p8
	mkdir -p $$(@D)
	sed '/str default_url =/s/hello-world\.cgi/$(1).cgi/' loader.p8 > $$(@D)/loader.p8
	cp bootstrap.asm $$(@D)/
	cd $$(@D) && $$(PROG8C) -target cx16 -srcdirs "$$(abspath $$(X16NET))/prog8" loader.p8
	cd $$(@D) && $$(TASS) -o $$(@F) bootstrap.asm
endef
$(eval $(call reader_build,wikipedia,PETSGI-WIKIPEDIA))
$(eval $(call reader_build,pod,PERLDOC))
$(eval $(call reader_build,readings,PETSGI-READINGS))
