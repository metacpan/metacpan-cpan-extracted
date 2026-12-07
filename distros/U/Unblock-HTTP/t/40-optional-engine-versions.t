use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Spec;
use Unblock::HTTP::_EngineFactory;

# Simulate installed optional modules without requiring native libraries.
for my $case (['h2', 'Unblock::HTTP2', '0.11', '0.13'],
              ['h3', 'Unblock::HTTP3', '0.13', '0.14']) {
    my ($protocol, $base, $old, $minimum) = @$case;
    for my $role (qw(Client Server)) {
        my $module = $base . '::' . $role;
        (my $file = "$module.pm") =~ s{::}{/}g;
        no strict 'refs';
        local $INC{$file} = __FILE__;
        local *{$module . '::VERSION'} = \$old;
        local *{$module . '::new'} = sub { die 'outdated engine was constructed' };
        my $ok = eval { Unblock::HTTP::_EngineFactory->create($role, $protocol); 1 };
        ok(!$ok, "$module $old is rejected before construction");
        like($@, qr/\Q$base $minimum\E or newer/, 'error states minimum version');
    }
}

# Exercise the actual receive test under a simulated old HTTP2 install.
# The required HTTP1 engine is real. Both optional roles are on disk
# so a mere require check would accept them (the original bug).
my $dir = tempdir(CLEANUP => 1);
my $modules = File::Spec->catdir($dir, 'Unblock', 'HTTP2');
make_path($modules);
for my $role (qw(Client Server)) {
    my $file = File::Spec->catfile($modules, "$role.pm");
    open my $fh, '>', $file or die "$file: $!";
    print {$fh} "package Unblock::HTTP2::$role; our \$VERSION = '0.11'; sub new { die 'old engine used' } 1;\n";
    close $fh or die "$file: $!";
}
open my $child, '-|', $^X, "-I$dir", '-Ilib', 't/14-server-receive.t'
    or die "cannot run receive regression: $!";
my $tap = do { local $/; <$child> };
ok(close($child), 'receive test succeeds with an outdated HTTP2 installed') or diag($tap);
my @h1 = $tap =~ /^ok \d+ - http\/1\.1 /mg;
my @skip = $tap =~ /^ok \d+ # skip Unblock::HTTP2 0\.13 or newer is required/mg;
is(scalar @h1, 5, 'all five HTTP1 receive subtests ran');
is(scalar @skip, 5, 'only the five HTTP2 subtests were skipped');
done_testing;
