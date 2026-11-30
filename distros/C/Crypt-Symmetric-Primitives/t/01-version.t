#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Find ();

my @modules;
# Told not to change directory, and to trust the names it finds, so that it
# also runs where perl was started with -T.
File::Find::find({ wanted => sub { push @modules, $File::Find::name if /\.pm\z/ }, no_chdir => 1, untaint => 1 }, 'lib');
@modules = sort @modules;

ok(scalar @modules, 'there are modules under lib');

my %version;
for my $file (@modules) {
    open my $fh, '<', $file or die "cannot read $file: $!";
    my $found;
    while (my $line = <$fh>) {
        last if $line =~ /^__END__/;
        if ($line =~ /^our \$VERSION = '([^']+)';/) {
            $found = $1;
            last;
        }
    }
    ok(defined $found, "$file declares a version");
    $version{$file} = $found // 'none';
}

my %distinct = map { $_ => 1 } values %version;
is(scalar keys %distinct, 1, 'every module is at one version')
    or diag explain \%version;

require Crypt::Symmetric::Primitives;
is($version{'lib/Crypt/Symmetric/Primitives.pm'}, $Crypt::Symmetric::Primitives::VERSION,
    'the version in the file is the version loaded');

open my $pod, '<', 'lib/Crypt/Symmetric/Primitives.pm' or die $!;
my $text = do { local $/; <$pod> };
like($text, qr/^Version \Q$Crypt::Symmetric::Primitives::VERSION\E$/m, 'the POD names the same version');

done_testing;
