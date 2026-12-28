use v5.36;
use Test2::V0;
use Test2::Tools::FastCheck;

# Mistakes are reported from the perspective of the caller

my $nat = fc->nat;

my @cases = (
    [
        sub { fc->integer(min => 3, max => 2) },
        qr/^fc->integer maximum value should be equal or greater than the minimum one/
    ],
    [ sub { fc->integer(min => 1.5) }, qr/^fc->integer minimum value should be an integer/ ],
    [ sub { fc->integer(max => 1.5) }, qr/^fc->integer maximum value should be an integer/ ],
    [
        sub { fc->integer(minimum => 3) },
        qr/^fc->integer received an unknown constraint 'minimum'/
    ],
    [
        sub { fc->integer(3) },
        qr/^fc->integer expects its constraints to be a hash reference or a list of pairs/
    ],
    [ sub { fc->nat(-1) }, qr/^fc->nat value should be greater than or equal to 0/ ],
    [ sub { fc->nat(1.5) }, qr/^fc->nat maximum value should be an integer/ ],
    [
        sub { fc->big_int(min => 2, max => 1) },
        qr/^fc->big_int expects max to be greater than or equal to min/
    ],
    [
        sub { fc->double(min => 2, max => 1) },
        qr/^fc->double constraints\.min must be smaller or equal to constraints\.max/
    ],
    [ sub { fc->double(min => 9 ** 9 ** 9 / 9 ** 9 ** 9) }, qr/^fc->double constraints\.min must be/ ],
    [ sub { fc->float(min => 0.1) }, qr/^fc->float constraints\.min must be a 32-bit float/ ],
    [ sub { fc->date(min => 2, max => 1) }, qr/^fc->date max must be greater or equal to min/ ],
    [ sub { fc->date(min => 'today') }, qr/^fc->date min must be a number of seconds/ ],
    [ sub { fc->date(min => fc->nat) }, qr/^fc->date min must be a number of seconds/ ],
    [ sub { fc->constant_from }, qr/^fc->constant_from expects at least one parameter/ ],
    [ sub { fc->map_to_constant }, qr/^fc->map_to_constant expects at least one option/ ],
    [
        sub {
            fc->map_to_constant({ num => 0, build => sub { } });
        },
        qr/^fc->map_to_constant expects at least one choice/
    ],
    [ sub { fc->string(unit => 'ascii') }, qr/^fc->string received an unknown unit 'ascii'/ ],
    [
        sub { fc->string(min_length => 3, max_length => 2) },
        qr/max_length to be greater than or equal to min_length/
    ],
    [
        sub { fc->string(size => 'huge') },
        qr/^Unable to compute lengths based on received size: huge/
    ],
    [ sub { fc->base64_string(min_length => 9, max_length => 8) }, qr/^fc->base64_string/ ],
    [ sub { fc->uuid(version => 16) }, qr/^Version 16 is not supported by fc->uuid/ ],
    [ sub { fc->uuid(version => [ 4, 4 ]) }, qr/^Version 4 has been requested at least twice/ ],
    [ sub { fc->uuid(version => []) }, qr/^Must provide at least one version/ ],
    [ sub { fc->lorem(max_count => 0) }, qr/^fc->lorem has to produce at least one word/ ],
    [ sub { fc->lorem(mode => 'chars') }, qr/^fc->lorem received an unknown mode 'chars'/ ],
    [ sub { fc->array('nat') }, qr/^fc->array expects to receive an arbitrary/ ],
    [
        sub { fc->array($nat, min_length => 3, max_length => 2) },
        qr/^fc->array expects max_length to be greater/
    ],
    [
        sub { fc->unique_array($nat, comparator => 'eq') },
        qr/^fc->unique_array received an unknown comparator 'eq'/
    ],
    [
        sub { fc->sparse_array($nat, min_num_elements => 3, max_length => 2) },
        qr/^fc->sparse_array: the minimal number of non-hole/
    ],
    [ sub { fc->subarray(3) }, qr/^fc->subarray expects an array reference/ ],
    [
        sub { fc->subarray([1], min_length => 2) },
        qr/^fc->subarray expects the minimal length to be between 0 and/
    ],
    [
        sub { fc->subarray([1], max_length => 2) },
        qr/^fc->subarray expects the maximal length to be between 0 and/
    ],
    [ sub { fc->big_int(min => 'inf') }, qr/^fc->big_int expects min and max to be integers/ ],
    [ sub { fc->big_int(max => 'one') }, qr/^fc->big_int expects min and max to be integers/ ],
    [
        sub { fc->shuffled_subarray([ 1, 2 ], min_length => 2, max_length => 1) },
        qr/^fc->shuffled_subarray expects the minimal length to be inferior/
    ],
    [ sub { fc->tuple($nat, 3) }, qr/^fc->tuple expects to receive only arbitraries/ ],
    [ sub { fc->record({ x => 3 }) }, qr/^fc->record expects an arbitrary for the key 'x'/ ],
    [
        sub { fc->record({ x => $nat }, required_keys => ['y']) },
        qr/^fc->record: required_keys cannot reference keys .* 'y'/
    ],
    [
        sub { fc->record([ x => $nat, x => $nat ]) },
        qr/^fc->record received the key 'x' twice/
    ],
    [ sub { fc->oneof }, qr/^fc->oneof expects at least one weighted arbitrary/ ],
    [ sub { fc->oneof($nat, 3) }, qr/^fc->oneof expects to receive only arbitraries/ ],
    [
        sub { fc->oneof({ weight => -1, arbitrary => $nat }) },
        qr/^fc->oneof expects weights to be superior or equal to 0/
    ],
    [
        sub { fc->oneof({ weight => 0.5, arbitrary => $nat }) },
        qr/^fc->oneof expects weights to be integer values/
    ],
    [
        sub { fc->oneof({ weight => 0, arbitrary => $nat }) },
        qr/^fc->oneof expects the sum of weights to be strictly superior to 0/
    ],
    [
        sub {
            fc->letrec(sub ($tie) { [] });
        },
        qr/^fc->letrec expects its builder to return a hash reference/
    ],
    [
        sub { fc->iterator($nat, min_length => -1) },
        qr/^fc->iterator expects min_length to be a positive integer or infinity/
    ],
    [
        sub { fc->iterator($nat, min_length => 3, max_length => 2) },
        qr/^fc->iterator expects min_length to be smaller/
    ],
    [ sub { fc->commands($nat) }, qr/^fc->commands expects an array reference of arbitraries/ ],
);

for my $case (@cases) {
    my ($code, $message) = @$case;
    my $error = dies { $code->() };
    like $error, $message, "$message";
    like $error, qr/ at \Q$0\E line \d+\.?\n\z/, '... blames the caller' unless !defined $error;
}

subtest 'missing arguments' => sub {
    like dies { fc->array() }, qr/^Too few arguments.* at \Q$0\E line/, 'reports the caller';
};

subtest 'equal bounds' => sub {
    my @texts = fc->sample(fc->base64_string(min_length => 8, max_length => 8), 20);
    is [ grep { length != 8 } @texts ], [], 'base64_string';

    my @arrays = fc->sample(fc->sparse_array($nat, min_num_elements => 3, max_length => 3), 20);

    my @wrong = grep {
        my $items = $_;
        @$items != 3 || grep { !exists $items->[$_] } 0 .. 2;
    } @arrays;

    is \@wrong, [], 'sparse_array: no room for a hole';
};

subtest letrec => sub {
    my $letrec = fc->letrec(sub ($tie) { +{ x => $tie->('y') } });

    like dies { fc->sample($letrec->{x}, 1) }, qr/y/, 'names the missing arbitrary';
};

subtest entity_graph => sub {
    my %arbs = (a => { id => $nat }, b => { id => $nat });

    my %invalid = (
        'unknown type'                                => { a => { x => { arity => '1', type => 'c' } } },
        'unknown arity'                               => { a => { x => { arity => '2', type => 'b' } } },
        'unknown strategy'                            => { a => { x => { arity => '1', type => 'b', strategy => 'z' } } },
        'Cannot mix types for the strategy successor' =>
            { a => { x => { arity => '0-1', type => 'b', strategy => 'successor' } } },
        'Cannot use an arity of 1 for the strategy successor' =>
            { a => { x => { arity => '1', type => 'a', strategy => 'successor' } } },
        'Some inverse relationships could not be matched' =>
            { a => { x => { arity => 'inverse', type => 'b', forward_relationship => 'y' } } },
    );

    for my $message (sort keys %invalid) {
        like dies { fc->entity_graph(\%arbs, $invalid{$message}) },
             qr/\Q$message\E.* at \Q$0\E line/, $message;
    }

    my sub to_b (@strategy) { return { arity => '1', type => 'b', @strategy } }

    my @alone = (strategy => 'exclusive');

    for my $fields ([ x => to_b(@alone), y => to_b() ], [ x => to_b(), y => to_b(@alone) ]) {
        like dies { fc->entity_graph(\%arbs, [ a => $fields ]) },
             qr/^Cannot mix exclusive with other strategies for type b at \Q$0\E line/,
             'exclusive and any';
    }

    for my $fields ([ x => to_b(@alone), y => to_b(@alone) ], [ x => to_b(), y => to_b() ]) {
        ok lives { fc->entity_graph(\%arbs, [ a => $fields ]) }, 'the same strategy twice';
    }
};

done_testing;
