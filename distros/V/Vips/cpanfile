# Perl dependencies of the Vips distribution, for cpanm / Carton:
#
#   cpanm --installdeps .
#
# The same list is declared in Makefile.PL; t/cpanfile.t checks that both
# agree. Not expressible here: libvips 8.14 or later with its development
# files (found with pkg-config) and a C compiler.

requires 'perl', '5.020';

requires 'Exporter';
requires 'IO::Handle';
requires 'Scalar::Util';
requires 'XSLoader';
requires 'overload';

on configure => sub {
    requires 'ExtUtils::MakeMaker', '7.12';    # XSMULTI
};

on test => sub {
    requires 'Test::More', '0.96';
    requires 'Cwd';
    requires 'File::Copy';
    requires 'File::Spec';
    requires 'File::Temp';
    requires 'FindBin';

    recommends 'Devel::Leak';     # t/operation-leak.t
    recommends 'Pod::Checker';    # t/operations-pod.t
    recommends 'threads';         # t/threads.t
};
