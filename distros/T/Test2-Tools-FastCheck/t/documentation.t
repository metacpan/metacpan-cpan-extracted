use v5.36;
use Test2::V0;
use POSIX qw(fmod);
use Test2::Tools::FastCheck;

# The examples of the documentation are valid

open my $fh, '<', $INC{'Test2/Tools/FastCheck.pm'} or die $!;

my $pod = do {
    local $/;
    <$fh>;
}
    =~ s/.*^__END__$//msr;

my ($reference)                           = $pod =~ /^=head1 ARBITRARIES$(.*?)^=head1 PLUGINS$/ms;
my ($x, $y, $max, $value, $complex, $arb) = (1, 9, 5, 'value', fc->nat, fc->nat);
my $num_examples = 0;

for my $line (grep { /^    fc->/ } split /\n/, $reference) {
    for my $code (split /\s{2,}(?=fc->)/, $line =~ s/^\s+|\s+#\s.*|;$//gr) {
        ++$num_examples;
        my $example = eval "no strict 'vars'; $code" // fail("$code: $@") // next;
        ok lives { fc->sample($example, 5) }, $code or diag $@;
    }
}

ok $num_examples > 50, "$num_examples examples";

subtest 'blocks of code' => sub {
    for my $name (qw(tree graph)) {
        my ($code) = $reference =~ /^    my \$$name = (.*?;)\n\n/ms;
        my $example = eval $code or fail("$name: $@"), next;
        ok lives { fc->sample($example, 5) }, $name or diag $@;
    }

    my ($division) = $pod =~ /^    (property 'division'.*?^    \};)/ms;
    ok eval($division), 'property using fc->pre' or diag $@;

    my ($assert) = $pod =~ /^    (fc->assert\(.*?;)$/m;
    ok lives { eval "$assert; 1" or die $@ }, 'fc->assert' or diag $@;
};

subtest 'custom arbitrary' => sub {
    my ($package) = $pod =~ /^    (package EvenArbitrary;.*?)^=head1/ms;
    ok eval "$package; 1", 'compiles' or diag $@;

    my $details = fc->check(fc->property(EvenArbitrary->new, sub ($n) { $n < 7 }), seed => 1);
    is $details->{counterexample}, [8], 'shrinks';
    is fc->check(fc->property(EvenArbitrary->new, sub ($n) { $n < 7 }), examples => [ [20] ])
       ->{counterexample}, [8], 'shrinks the examples';
};

subtest 'every method is documented' => sub {
    open my $api, '<', $INC{'Test2/Tools/FastCheck/API.pm'} or die $!;

    my ($methods) = do {
        local $/;
        <$api>;
    }
            =~ /%METHODS = \((.*?)^\);/ms;

    # Only needed to extend the library
    my %internal = map { $_ => 1 } qw(
        clone_if_needed create_depth_identifier get_depth_context_for has_clone_method has_to_string_method hash
        set_clone_method set_to_string_method
    );

    for my $name (map { split } $methods =~ /qw\((.*?)\)/gs) {
        ok $pod =~ /\b\Q$name\E\b/, $name unless $internal{$name};
    }
};

done_testing;
