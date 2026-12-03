use strict;
use warnings;
use FindBin qw($Bin);
use File::Spec;
use Test::More;

BEGIN {
    plan skip_all => 'Pod::Checker is not installed'
        unless eval { require Pod::Checker; 1 };
}

my $generator = File::Spec->catfile($Bin, '..', 'tools', 'gen-operations-pod.pl');
my $shipped   = File::Spec->catfile($Bin, '..', 'lib', 'Vips', 'Operations.pod');

sub pod_errors {
    my ($text) = @_;
    open my $in, '<', \$text or die;
    my $log = '';
    open my $out, '>', \$log or die;
    my $checker = Pod::Checker->new(-warnings => 1);
    $checker->parse_from_file($in, $out);
    return ($checker->num_errors, $checker->num_warnings, $log);
}

subtest 'generator output for the installed libvips' => sub {
    plan tests => 8;

    my @inc = map { "-I$_" } grep { !ref } @INC;
    my $pod = `"$^X" @inc "$generator"`;
    is($?, 0, 'generator runs');

    my ($errors, $warnings, $log) = pod_errors($pod);
    is($errors, 0, 'no POD errors') or diag($log);
    is($warnings, 0, 'no POD warnings') or diag($log);

    like($pod, qr/^=head2 resize$/m, 'resize documented');
    like($pod, qr/my \$out = \$in->resize\(\$scale\);/, 'resize synopsis');
    like($pod, qr/default C<VIPS_KERNEL_LANCZOS3>/, 'enum default as a Vips::Const name');
    like($pod, qr/my \$drawn = \$image->draw_circle\(/, 'draw operation returns the drawn copy');
    like($pod, qr/my \(\$out, \$opt\) = \@\{ \$in->max\(x => 1\) \};/, 'optional results');
};

subtest 'shipped reference' => sub {
    plan tests => 2;

    ok(-f $shipped, 'lib/Vips/Operations.pod exists');
    my $text = do { local (@ARGV, $/) = $shipped; <> };
    my ($errors, undef, $log) = pod_errors($text);
    is($errors, 0, 'shipped POD is valid') or diag($log);
};

done_testing();
