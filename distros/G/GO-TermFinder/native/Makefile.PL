use ExtUtils::MakeMaker;
use File::Spec;
use strict;
use warnings;

use constant CYGWIN => $^O =~ /cygwin/i ? 1 : 0;
use constant MSWIN  => $^O =~ /MSWin32|Windows_NT/i ? 1 : 0;

my $configured = $ENV{CXX};
my $suffix = MSWIN || CYGWIN ? '.exe' : '';
my @compilers = defined($configured) && length($configured)
    ? ($configured)
    : map { $_ . $suffix } ('g++', 'c++', 'clang++');

my $compiler;
for my $candidate (@compilers) {
    my ($volume, $directory) = File::Spec->splitpath($candidate);
    my @paths = length($volume) || length($directory)
        ? ($candidate)
        : map { File::Spec->catfile($_, $candidate) } File::Spec->path();
    if (grep { -f $_ && -x _ } @paths) {
        $compiler = $candidate;
        last;
    }
}

unless (defined $compiler) {
    my $searched = join(', ', @compilers);
    die "GO-TermFinder requires a C++ compiler. Could not find: $searched.\n"
      . "Install a C++ compiler, add it to PATH, or set CXX to its executable.\n";
}

my %makeArgs = (
    'NAME'   => 'GO::TermFinder::Native',
    'LIBS'   => ['-lm'],
    'CC'     => $compiler,
    'LD'     => $compiler,
    'OBJECT' => 'Distributions.o Native_wrap.o',
);

if (CYGWIN) {
    $makeArgs{LDDLFLAGS} = q[-shared];
}

if ($^O eq 'linux') {
    $makeArgs{dynamic_lib} = { OTHERLDFLAGS => '-lstdc++' };
}

WriteMakefile(%makeArgs);
