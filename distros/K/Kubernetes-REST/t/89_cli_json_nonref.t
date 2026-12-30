#!/usr/bin/env perl
# The CLI's --output json encoder has to take whatever a command hands to
# format_output, and that is not always a hash or an array: a result can be a
# bare scalar such as 0. Cpanel::JSON::XS refuses to encode one unless
# allow_nonref is on ("hash- or arrayref expected (not a simple scalar ...)"),
# which is how t/88 died on CPAN Testers under perl 5.30 - 5.40.
use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib", "$FindBin::Bin/../lib";

use Test::Kubernetes::Mock qw(mock_api);
use JSON::MaybeXS ();
use Kubernetes::REST::CLI;

sub stdout_of {
    my ($code) = @_;
    my $output = '';
    open my $saved, '>&', \*STDOUT or die "dup STDOUT: $!";
    {
        local *STDOUT;
        open STDOUT, ">", \$output or die "STDOUT to scalar: $!";
        eval { $code->(); 1 } or diag "died: $@";
        close STDOUT;
    }
    open STDOUT, '>&', $saved or die "restore STDOUT: $!";
    return $output;
}

my $backend = JSON::MaybeXS::JSON();
subtest "default encoder of Kubernetes::REST::CLI ($backend)" => sub {
    my $root = Kubernetes::REST::CLI->new(output => 'json', api => mock_api());
    ok $root->json->get_allow_nonref, 'allow_nonref is on';
    is stdout_of(sub { $root->format_output(0) }),        "0\n",      'bare 0';
    is stdout_of(sub { $root->format_output('ready') }),  "\"ready\"\n", 'bare string';
};

done_testing;
