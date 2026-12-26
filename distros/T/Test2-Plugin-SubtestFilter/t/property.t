use Test2::V0;
use Test2::Require::Module 'Test2::Tools::FastCheck';
use Test2::Tools::FastCheck;
use File::Temp qw(tempfile);
use utf8;
use lib 't/lib';
use TestHelper;

# Each node contains a name and an array of children.
sub forest {
    my ($depth) = @_;
    my $children = $depth ? forest($depth - 1) : fc->constant([]);
    my $node = fc->tuple(fc->constant_from('x', 'two words', '日本', 'leaf'), $children);
    return fc->array($node, min_length => $depth == 2 ? 1 : 0, max_length => 2);
}

# Give siblings distinct names and record body IDs in execution order.
sub render {
    my ($nodes, $id) = @_;
    my $source = '';
    for my $i (0 .. $#$nodes) {
        my ($name, $children) = @{$nodes->[$i]};
        my $here = $$id++;
        $source .= "subtest '$i$name' => sub { push \@ran, $here; ok 1;\n";
        $source .= render($children, $id);
        $source .= "};\n";
    }
    return $source;
}

sub selected {
    my ($nodes, $prefix, $inherit, $regex, $id) = @_;
    my @want;
    for my $i (0 .. $#$nodes) {
        my ($name, $children) = @{$nodes->[$i]};
        my $here = $$id++;
        my $full = "$prefix$i$name";
        my $match = $inherit || $full =~ $regex;
        my @below = selected($children, "$full ", $match, $regex, $id);
        push @want, $here, @below if $match || @below;
    }
    return @want;
}

property 'run matches, their ancestors and all their descendants in order' =>
    [forest(2), fc->constant_from(undef, 'leaf', '日本', 'missing', '^0x$', 'x .*leaf', 'two words')],
    sub {
        my ($roots, $filter) = @_;
        my ($id, $next) = (0, 0);
        my $body = render($roots, \$id);
        my ($fh, $file) = tempfile(DIR => '.', UNLINK => 1);
        binmode $fh, ':encoding(UTF-8)';
        print $fh "use utf8; use Test2::V0; use Test2::Plugin::SubtestFilter;\n",
            "my \@ran; ok 1;\n", $body, "done_testing; print \"# ran \@ran\\n\";\n";
        close $fh or die $!;
        my $tap = run_test_file($file, $filter, 0);
        my ($ran) = $tap =~ /^# ran (.*)$/m;
        my $regex = defined $filter ? qr/$filter/ : qr/.*/;
        my @want = selected($roots, '', 0, $regex, \$next);
        is $ran, "@want", "filter=" . ($filter // '<unset>') . "\n$body";
    }, examples => [
        [[['x', [['leaf', []], ['two words', []]]]], '^0x$'],
        [[['x', [['leaf', []], ['two words', []]]]], '^0x 0leaf$'],
        [[['日本', []]], undef],
    ], num_runs => 12;

done_testing;
