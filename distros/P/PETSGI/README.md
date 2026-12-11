# PETSGI

PETSGI serves executable BASIC pages from an ordinary Perl CGI. The working demo
uses the Commander X16 emulator with an R49 ROM, the serial-network overlay, and
the x16net driver. Press Enter in the loader to open the demo. The server supplies
the menu, clock, and two short readings.

- [Quick start and project wiki](https://github.com/oodler577/p5-PETSGI/wiki)
- [X16 loader and build](client/x16/serialcard/README.md)
- [CGI and example pages](cgi-bin/x16/serialcard/hello-world.cgi)

In a Git checkout, install the prerequisites in `cpanfile` and run `make test`.
In an unpacked CPAN distribution, use `perl Makefile.PL` and `make test`.
The installed manuals are `PETSGI::Manual::Keywords`,
`PETSGI::Manual::Cookbook`, and `PETSGI::Manual::Deployment`.

Release maintainers can run `make prepare` after installing Dist::Zilla and
the author dependencies reported by `dzil authordeps --missing`. The target
tests, builds and stages the archive under `releases/`.

The X16 loader has its own Makefile. The Perl suite also exercises the inherited
PETdisk MAX and Meatloaf bindings with protocol fixtures.

Inline Perl and text files produce the same page description. The X16 renderer
owns the BASIC load address, text encoding, and navigation calls. The CGI adapter
uses CGI::Tiny and Dispatch::Fu to select a page and send the bytes.

The [original PETSGI prototype](https://github.com/retrodores/PETSGI) provided
the BASIC writer, PETdisk MAX protocol work, and semantic page design. The redux
snapshot supplied request and resource classes, CGI adapters, the Meatloaf
binding, and tests. The project wiki describes the supported profiles.
The X16 loader uses [x16net](https://github.com/retrodores/x16net).

## Catholic social teaching

Leo XIII's *Rerum Novarum* §20 teaches that employers owe workers justice and
must respect their dignity. Leo XIV's *Magnifica Humanitas* §105 calls for
clear responsibility for the people who design and use AI.
[Leo XIII](https://www.vatican.va/content/leo-xiii/en/encyclicals/documents/hf_l-xiii_enc_15051891_rerum-novarum.html)
· [Leo XIV](https://press.vatican.va/content/leo-xiv/en/encyclicals/documents/20260515-magnifica-humanitas.html)

In PETSGI we apply those teachings by keeping the program legible to the people
who maintain and host it, and by giving the person at the X16 a choice of server,
page, and when to quit. The CGI's [reading files](server/x16/apps/hello-world/readings) contain
short attributed paraphrases and examples of how the project applies them.
