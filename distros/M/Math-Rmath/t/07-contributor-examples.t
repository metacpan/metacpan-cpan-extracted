use v5.36;
use Test::More;

# Keep the contributor's complete worked example executable, not just plausible.
open my $child, '-|', $^X, '-Mblib', 'examples/NUMERICAL_CONTRIBUTIONS.pl'
    or die "Cannot run contributor examples: $!";
my $output = do { local $/; <$child> // '' };
my $success = close $child;
ok($success, 'the contributor numerical examples pass') or diag($output);
like($output, qr/^1\.\.[1-9]\d*\s*$/m, 'the worked example executes its assertions');
done_testing;
