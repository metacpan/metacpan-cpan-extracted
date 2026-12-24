use strict;
use warnings;
use Test::More;

# Runs the tests of Tree::Simple 1.34 (t/SimpleTree, unchanged from upstream) against Tree::Indexed::Simple:
# t/shim/Tree/Simple.pm stands in for the real module.
# The same files run against the real one with: prove t/SimpleTree/*.t

my @inc = map { "-I$_" } 't/shim', grep { !ref } @INC;
my %needs = (
    '12_Tree_Simple_exceptions_test.t' => ['Test::Exception'],
    '14_Tree_Simple_leak_test.t'       => ['Test::Memory::Cycle'],
    # the visitor comes with the real Tree::Simple distribution
    '20_Tree_Simple_Visitor_test.t'    => ['Tree::Simple::Visitor'],
    '21_Tree_Simple_Visitor_test.t'    => ['Tree::Simple::Visitor'],
);

# run perl, return exit status and combined output
sub run {
    my @args = @_;
    my $pid = open(my $out, '-|') // die "fork: $!";
    if (!$pid) {
        open STDERR, '>&', \*STDOUT;
        exec $^X, @inc, @args;
        die "exec: $!";
    }
    local $/;
    my $text = <$out>;
    close $out;
    return ($?, $text);
}

my ($status) = run('-e',
    'require Tree::Simple; exit !Tree::Simple->isa("Tree::Indexed::Simple")');
is($status, 0, 'the tests load the adapter as Tree::Simple');

my @files = sort glob 't/SimpleTree/*.t';
ok(scalar @files, 'test files found');

for my $file (@files) {
    my ($name) = $file =~ m{([^/]+)$};
  SKIP: {
        for my $module (@{ $needs{$name} || [] }) {
            skip "$module required for $name", 1 unless eval "require $module; 1";
        }
        my ($exit, $output) = run($file);
        is($exit, 0, $name)
          or diag join "\n", grep { !/^ok / } split /\n/, $output;
    }
}

done_testing;
