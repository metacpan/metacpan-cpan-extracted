use strict;
use warnings;
use FindBin qw($Bin);
use File::Spec;
use Test::More;

# cpanfile and Makefile.PL declare the same dependencies; compare cpanfile
# with MYMETA.json, which Makefile.PL writes.

my $root     = File::Spec->catdir($Bin, '..');
my $cpanfile = File::Spec->catfile($root, 'cpanfile');
my $mymeta   = File::Spec->catfile($root, 'MYMETA.json');

plan skip_all => 'cpanfile not found' unless -f $cpanfile;
plan skip_all => 'MYMETA.json not found (run perl Makefile.PL)' unless -f $mymeta;
plan skip_all => 'JSON::PP is not installed' unless eval { require JSON::PP; 1 };

# Evaluate the cpanfile DSL into { phase => { relationship => { module => version } } }.
my %cpan;
{
    package CpanfileDSL;
    our ($phase, $prereqs) = ('runtime');
    sub _add { my ($rel, $module, $version) = @_; $prereqs->{$phase}{$rel}{$module} = $version // 0 }
    sub requires   { _add('requires',   @_) }
    sub recommends { _add('recommends', @_) }
    sub suggests   { _add('suggests',   @_) }
    sub on { my ($p, $code) = @_; local $phase = $p; $code->() }
    $prereqs = \%cpan;
    my $code = do { open my $f, '<', $cpanfile or die "$cpanfile: $!"; local $/; <$f> };
    eval "package CpanfileDSL; $code; 1" or die "cpanfile: $@";
}

my $meta = JSON::PP->new->decode(do { open my $f, '<', $mymeta or die; local $/; <$f> });
my %make;
for my $phase (qw(runtime configure test)) {
    for my $rel (qw(requires recommends)) {
        my $list = $meta->{prereqs}{$phase}{$rel} or next;
        $make{$phase}{$rel} = { %$list };
    }
}
# MakeMaker adds itself to configure / build requirements with its own
# version; only compare what Makefile.PL declares.
delete $make{configure}{requires}{'ExtUtils::MakeMaker'};
delete $cpan{configure}{requires}{'ExtUtils::MakeMaker'};

for my $phase (qw(runtime configure test)) {
    for my $rel (qw(requires recommends)) {
        my $c = $cpan{$phase}{$rel} // {};
        my $m = $make{$phase}{$rel} // {};
        # versions compare as numbers ("0.96" vs "0.96", "5.020" vs "5.020000")
        my %c = map { $_ => 0 + $c->{$_} } keys %$c;
        my %m = map { $_ => 0 + $m->{$_} } keys %$m;
        is_deeply(\%c, \%m, "$phase $rel: cpanfile matches Makefile.PL");
    }
}

done_testing();
