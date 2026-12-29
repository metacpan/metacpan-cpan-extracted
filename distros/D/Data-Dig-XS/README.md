# Data::Dig::XS

Makes `dig` and `dig_m`, the functions of
[Data::Dig](https://metacpan.org/pod/Data::Dig), several times faster, with
their common steps in XS.

Data::Dig loads it automatically if it is available. See the POD in
`lib/Data/Dig/XS.pm` for the few ways it differs from the pure-Perl version in
Data::Dig.

# INSTALLATION

Data::Dig::XS needs Perl 5.8.1 or later, Data::Dig 0.030 or later and a C
compiler. From CPAN:

    cpanm Data::Dig::XS

From a checkout:

    cpanm --installdeps .
    perl Makefile.PL
    make
    make test
    make install
