use strict;
use warnings;
use Test::More;
use Perl::APIReference;

my @Perls = sort keys %Perl::APIReference::Perls;

plan tests =>
  (scalar(@Perls) * 3)
  + 11  # newest, newest_devel, dotted forms, supported_versions, entry()
  + 8   # 5.40+ / 5.44.0 consolidated & nested entries
  + 3;  # invalid/dropped versions

my %checked_canonical;
foreach my $version (@Perls) {
  my $err;
  my $obj;
  ok(
    eval {
      $obj = Perl::APIReference->new(perl_version => $version);
      1;
    } || do { $err = $@ || 'Zombie Error'; 0 },
    "load $version"
  ) or diag("Caught exception for $version: $err");

  my ($maj, $min) = $Perl::APIReference::Perls{$version} =~ /^V5_(\d{3})_(\d{3})$/;
  my $expected_pv = sprintf("5.%03u%03u", $maj, $min);
  is($obj->perl_version, $expected_pv, "$version has expected perl_version $expected_pv");

  my $idx = $obj->index;
  ok($idx->{newRV_inc}, "Version $version has docs on newRV_inc");

  # Deep-validate each distinct canonical version once
  if (!$checked_canonical{$expected_pv}++) {
    my $bad = 0;
    while (my ($k, $e) = each %$idx) {
      if (!defined $e->{name} || $e->{name} ne $k || !defined $e->{text} || !length($e->{text})) {
        diag("Bad entry '$k' in $expected_pv");
        $bad++;
        last if $bad >= 5;
      }
    }
    die "Corrupt or empty entries in $expected_pv" if $bad;
  }
}

# Special version selectors and dotted forms
for my $sel ('newest', 'newest_devel', '5.44.0', '5.40.2', '5.6.0') {
  my $obj = eval { Perl::APIReference->new(perl_version => $sel) };
  isa_ok($obj, 'Perl::APIReference', "selector '$sel'");
}

my @supported = Perl::APIReference->supported_versions;
ok(@supported >= 80, 'supported_versions returns full list');
is($supported[0],  '5.006000', 'oldest supported version is 5.006000');
is($supported[-1], $Perl::APIReference::NewestStableAPI, 'newest supported matches $NewestStableAPI');

my $latest = Perl::APIReference->new(perl_version => 'newest');
ok(defined $latest->entry('newRV_inc'), 'entry("newRV_inc") returns entry');
is($latest->entry('newRV_inc')->{name}, 'newRV_inc', 'entry("newRV_inc") has name');
is($latest->entry('__nonexistent_api_symbol__'), undef, 'entry() returns undef for unknown symbol');

# Regression checks for 5.40+ / 5.44.0 parser fixes
for my $v ('5.40.0', '5.44.0') {
  my $api = Perl::APIReference->new(perl_version => $v);
  my $t1 = $api->entry('av_tindex');
  my $t2 = $api->entry('av_top_index');
  ok(defined $t1 && length($t1->{text}) > 50, "$v av_tindex has non-empty docs");
  ok(defined $t2 && $t2->{text} eq $t1->{text}, "$v av_top_index shares consolidated docs");

  my $exit_flags = $api->entry('PL_exit_flags');
  ok(defined $exit_flags && $exit_flags->{text} =~ /U8\s+PL_exit_flags/,
    "$v PL_exit_flags preserves prototype after nested list");
  ok(!defined $api->entry('* 0 - none'), "$v has no bogus nested bullet entry");
}

# Dropped / invalid versions croak
for my $bad_v ('5.26.4', '5.14.5', '9.99.0') {
  ok(!eval { Perl::APIReference->new(perl_version => $bad_v); 1 },
    "bad/dropped version '$bad_v' croaks");
}
