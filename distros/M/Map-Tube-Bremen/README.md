A Map::Tube implementation for the Bremen-Niedersachsen Regio-S-Bahn and trams.

This module allows to find the shortest route between any two given tube
stations in Bremen and surrounding Niedersachsen. This covers regional
trains; no underground lines proper exist in the area.

All interesting methods are provided by the role L<Map::Tube>.

To build this module, use the classical steps:

* perl Makefile.PL
* make
* make test
* make install

(If you are using Strawberry Perl under Windows, you may want to replace "make"
with "gmake".)
