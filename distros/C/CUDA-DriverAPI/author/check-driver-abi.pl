#!/usr/bin/env perl
# Checks that every driver function in CU_FUNCTIONS (lib/CUDA/DriverAPI.xs)
# exists in CUDA 12.0 and that its pointer type, taken from the prototype in
# cuda.h, is the ABI cuGetProcAddress returns when asked for version 12000.
# cudaTypedefs.h declares one PFN_<name>_v<version> per ABI; the newest one up
# to 12000 is the one the module gets.
#
#   perl author/check-driver-abi.pl [cuda-include-dir]
use v5.40;
use File::Temp ();

# Without a toolkit (e.g. the lint job) there is nothing to check; CI runs it
# again in the test jobs, which have one and set CI.
my $include = shift // find_include() // do {
    die "no CUDA Toolkit with cudaTypedefs.h found\n"
        if $ENV{CI} && grep { length($ENV{$_} // '') } qw(CUDA_HOME CUDA_PATH);
    say 'no CUDA Toolkit found; skipped';
    exit 0;
};
my $typedefs = do {
    open my $fh, '<', "$include/cudaTypedefs.h" or die "$include/cudaTypedefs.h: $!\n";
    local $/;
    <$fh>;
};
my $xs = do {
    open my $fh, '<', 'lib/CUDA/DriverAPI.xs' or die "lib/CUDA/DriverAPI.xs: $!\n";
    local $/;
    <$fh>;
};

my ($list) = $xs =~ /#define CU_FUNCTIONS\(X\)(.*?)\n\n/s or die "CU_FUNCTIONS not found\n";
my @names = $list =~ /X\((\w+)\)/g;

my (@errors, @asserts);
for my $name (@names) {
    my @versions = sort { $a <=> $b } $typedefs =~ /\bPFN_\Q$name\E_v(\d+)\b/g;
    if (!@versions) {
        push @errors, "$name: no PFN_${name}_v* in cudaTypedefs.h";
        next;
    }
    my @usable = grep { $_ <= 12000 } @versions;
    if (!@usable) {
        push @errors, "$name: introduced in $versions[0], after CUDA 12.0; resolve it as optional with a typedef";
        next;
    }
    push @asserts, sprintf '_Static_assert(__builtin_types_compatible_p(__typeof__(&%s), PFN_%s_v%d), "%s");',
        $name, $name, $usable[-1], "$name: the cuda.h prototype is not the ABI of version 12000";
}

if (@asserts) {
    my $c = File::Temp->new(SUFFIX => '.c');
    print {$c} "#include <cuda.h>\n#include <cudaTypedefs.h>\n", map { "$_\n" } @asserts;
    close $c;
    system($ENV{CC} // 'cc', '-fsyntax-only', "-I$include", "$c") == 0
        or push @errors, 'a pointer type does not match its CUDA 12.0 ABI (see the compiler output above)';
}

say for @errors;
say scalar(@names) . ' driver functions checked' unless @errors;
exit(@errors ? 1 : 0);

# Like builder/MyBuilder.pm: CUDA_HOME or CUDA_PATH, if set, is the only place
# looked at.
sub find_include () {
    my ($var)    = grep { length($ENV{$_} // '') } qw(CUDA_HOME CUDA_PATH);
    my $explicit = defined $var ? $ENV{$var} : undef;
    my @homes    = ($explicit);
    unless (defined $explicit) {
        my @nvcc = grep { -x "$_/nvcc" } split /:/, $ENV{PATH} // '';
        @homes = (map { s{/bin\z}{}r } @nvcc);
        push @homes, '/usr/local/cuda', reverse(sort { _version($a) <=> _version($b) } glob '/usr/local/cuda-*'),
            '/opt/cuda';
        push @homes, $ENV{CONDA_PREFIX} if defined $ENV{CONDA_PREFIX};
        push @homes, '/usr';
    }
    for my $home (@homes) {
        return "$home/include" if -f "$home/include/cudaTypedefs.h";
    }
    return undef;
}

# cuda-12.10 sorts after cuda-12.9 and cuda-9.2.
sub _version ($dir) {
    my ($major, $minor) = $dir =~ /-(\d+)\.(\d+)\z/ or return 0;
    return $major * 1000 + $minor;
}
