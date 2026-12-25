use v5.36;
use lib 't/lib';
use AsyncSuite;
use Test2::V0;
use Test2::Tools::FastCheck;

# The examples of the documentation using async subs

BEGIN {
    load_or_skip('Future::AsyncAwait')
}

use Future::AsyncAwait;

open my $fh, '<', $INC{'Test2/Tools/FastCheck.pm'} or die $!;

my ($section) = do {
    local $/;
    <$fh>;
}
    =~ /^=head1 ASYNCHRONOUS CODE$(.*?)^=head1 /ms;

package Store {
    sub new ($class) { bless {}, $class }

    async sub set ($self, $key, $value) {
        $self->{$key} = $value;
        return;
    }

    async sub get ($self, $key) { $self->{$key} }
}

subtest 'asynchronous property' => sub {
    my ($code) = $section =~ /^    (property 'keeps.*?^    \};)/ms;
    my $store = Store->new;
    ok eval($code), 'passes' or diag $@;
};

subtest 'race condition' => sub {
    my ($code)     = $section =~ /^    (package SearchBox.*?^    \};)/ms;
    my ($expected) = $section =~ /^    # (Counterexample: .*?)\n\n/ms;

    # The order does not get shrunk: another seed can lead to a longer counterexample
    fc->configure_global(seed => 6);
    my $events = intercept { eval "$code; 1" or die $@ };
    fc->reset_configure_global;

    my $report = $events->[0]->facet_data->{info}[0]{details};
    my ($got) = $report =~ /^(Counterexample: .*?)\nShrunk/ms;
    is $got, $expected =~ s/^    # //gmr, 'same counterexample';
};

done_testing;
