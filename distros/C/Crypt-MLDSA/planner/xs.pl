use v5.24;
use warnings;
use Config;
use ExtUtils::Manifest qw(maniread);

die "OS unsupported (requires ASCII Perl on Linux, macOS or Windows)\n"
    unless $^O =~ /\A(?:linux|darwin|MSWin32)\z/ && ord('A') == 65;

load_extension('Dist::Build::XS');
load_extension('Dist::Build::XS::Conf');

my $vendor = 'vendor/mldsa-native/mldsa';
my @deps = ('src/backend.h', sort grep { m{^$vendor/} } keys %{maniread()});
my @sources = ({ source => 'src/perl_mldsa_adapter.c', dependencies => \@deps });
my $arch = $Config{archname} =~ /aarch64|arm64/i ? 'armv8-a' : 'x86-64';
my @flags = ('-DPM_NATIVE');
push @flags, "-march=$arch" unless $^O eq 'darwin';

# The AVX2 and NEON backends need 64-bit little-endian x86-64 or AArch64.
my $native = $Config{ptrsize} == 8 && $Config{byteorder} eq '12345678'
    && ($^O eq 'darwin' || $Config{archname} =~ /x86_64|amd64|aarch64|arm64/i);

if ($native && $^O ne 'MSWin32' && !$ENV{CRYPT_MLDSA_PORTABLE} && try_compile_run(
    source => qq{#include "backend.h"\nint main(void) { return 0; }\n},
    run => 0, quiet => 1,
    include_dirs => ['src', $vendor],
    extra_compiler_flags => \@flags,
    extra_linker_flags => [@flags, "-I$vendor", 'src/backend.S'],
)) {
    push_extra_compiler_flags(@flags);
    push @sources, {
        source       => 'src/backend.S',
        object       => "src/backend$Config{obj_ext}",
        dependencies => \@deps,
    };
}

add_xs(
    include_dirs  => ['src', $vendor],
    dependencies  => ['Build', 'src/perl_mldsa_adapter.h'],
    extra_sources => \@sources,
);
