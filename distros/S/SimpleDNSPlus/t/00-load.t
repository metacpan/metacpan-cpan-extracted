use 5.014;
use warnings;

use File::Find qw(find);
use Test::More;

# Found on disk instead of listed here, so that a new module cannot be left out.
my @modules;
find(
  sub {
    return if !/[.]pm\z/;
    push @modules, ($File::Find::name =~ s{\Alib/}{}r =~ s{[.]pm\z}{}r =~ s{/}{::}gr);
  },
  'lib'
);
@modules = sort @modules;

ok(scalar(grep { $_ eq 'SimpleDNSPlus' } @modules), 'the modules were found');

for my $module (@modules) {
  use_ok($module) or BAIL_OUT("$module failed to load");
  is($module->VERSION, SimpleDNSPlus->VERSION, "$module has the version of the distribution");
}

# Two decimals, and an underscore with two more digits in a trial release.
like(
  SimpleDNSPlus->VERSION,
  qr/\A\d+[.]\d{2}(?:_\d{2})?\z/,
  'the version is written as 4.00 or 3.99_01'
);
like(
  documented_version(),
  qr/\AVersion \Q$SimpleDNSPlus::VERSION\E[.]\z/,
  'the documentation names the same version'
);

diag("Testing SimpleDNSPlus $SimpleDNSPlus::VERSION on Perl $] ($^O)");

done_testing;

sub documented_version {
  open my $handle, '<', $INC{'SimpleDNSPlus.pm'} or die "Cannot read the module: $!\n";
  my $page = do { local $/ = undef; <$handle> };
  close $handle or die "Cannot read the module: $!\n";
  my ($paragraph) = $page =~ /^=head1 VERSION\n\n(.+)$/m;
  return $paragraph // 'no VERSION section';
}
