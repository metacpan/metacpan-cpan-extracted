#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Find ();

my @modules;
File::Find::find({ wanted => sub { push @modules, $File::Find::name if /\.pm\z/ }, no_chdir => 1, untaint => 1 }, 'lib');
@modules = sort @modules;

ok(scalar @modules, 'there are modules under lib');

my %version;
for my $file (@modules) {
    open my $fh, '<', $file or die "cannot read $file: $!";
    my $text = do { local $/; <$fh> };
    close $fh;
    my ($code, $pod) = split /^__END__$/m, $text, 2;
    my ($found) = $code =~ /^our \$VERSION = '([^']+)';/m;
    ok(defined $found, "$file declares a version");
    $version{$file} = $found // 'none';
    like($pod // '', qr/^Version \Q$version{$file}\E$/m, 'and its POD names the same version');
    is(scalar(() = $code =~ /^package /mg), 1, 'it holds one package');
}

my %distinct = map { $_ => 1 } values %version;
is(scalar keys %distinct, 1, 'every module is at one version')
    or diag explain \%version;

require Video::Kaleidoscope;
is($version{'lib/Video/Kaleidoscope.pm'}, $Video::Kaleidoscope::VERSION,
    'the version in the file is the version loaded');

done_testing;
