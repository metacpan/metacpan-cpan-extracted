=pod

Properties of the Result::Simple functions, which hold for any list of results.

=cut

use Test2::V0 qw(is like dies done_testing);
use Test2::Require::Module 'Test2::Tools::FastCheck';

use lib "t/lib";
use TestType qw( Int NonEmptyStr );

use Test2::Tools::FastCheck;
use Result::Simple qw(
    ok
    err
    result_for
    chain
    pipeline
    combine
    combine_with_all_errors
    flatten
    match
);

# Falsy values are values like any other, but they are not errors
my $value = fc->oneof(
    fc->constant_from(undef, 0, '0', '', '0 but true'),
    fc->integer,
    fc->string(unit => 'binary'),
    fc->array(fc->integer),
);
my $error = $value->filter(sub { $_[0] });

my $result = fc->oneof(
    $value->map(sub { [ ok($_[0]) ] }),
    $error->map(sub { [ err($_[0]) ] }),
);
my $results = fc->array($result);

property 'combine returns all the values, or the first error' => [$results], sub {
    my ($results) = @_;
    my @errors = grep { $_ } map { $_->[1] } @$results;

    my $expected = @errors ? [ undef, $errors[0] ] : [ [ map { $_->[0] } @$results ], undef ];
    is [ combine(flatten(@$results)) ], $expected;
};

property 'combine_with_all_errors returns all the values, or all the errors' => [$results], sub {
    my ($results) = @_;
    my @errors = grep { $_ } map { $_->[1] } @$results;

    my $expected = @errors ? [ undef, \@errors ] : [ [ map { $_->[0] } @$results ], undef ];
    is [ combine_with_all_errors(flatten(@$results)) ], $expected;
};

property 'pipeline and chain call the functions until the first error' => [$result, $results], sub {
    my ($first, $others) = @_;

    # Each function returns the next result, whatever it is given
    my @given;
    my @functions = map { my $next = $_; sub { push @given, $_[0]; @$next } } @$others;

    my @expected_given;
    my $last = $first;
    for my $next (@$others) {
        last if $last->[1];
        push @expected_given, $last->[0];
        $last = $next;
    }

    is [ pipeline(@functions)->(@$first) ], $last, 'pipeline';
    is \@given, \@expected_given, 'pipeline: arguments';

    @given = ();
    my @chained = @$first;
    @chained = chain($_, @chained) for @functions;
    is \@chained, $last, 'chain';
    is \@given, \@expected_given, 'chain: arguments';
};

property 'match calls the function of the branch' => [$result], sub {
    my ($result) = @_;
    my ($value, $error) = @$result;

    my @calls;
    my $handler = match(
        sub { push @calls, [ success => @_ ]; 'returned by success' },
        sub { push @calls, [ failure => @_ ]; 'returned by failure' },
    );

    is $handler->(@$result), $error ? 'returned by failure' : 'returned by success';
    is \@calls, [ $error ? [ failure => $error ] : [ success => $value ] ];
};

sub checked { @{$_[0]} }
result_for checked => Int, NonEmptyStr;

property 'result_for accepts nothing but a value of type T, or an error of type E' => [
    fc->oneof($result, fc->tuple($value, $value), fc->array($value, max_length => 3)),
], sub {
    my ($returned) = @_;
    my ($value, $error) = @$returned;

    my $valid = @$returned == 2 && (
        $error ? !defined $value && NonEmptyStr->check($error)
               : !defined $error && Int->check($value)
    );

    if ($valid) {
        is [ checked($returned) ], $returned;
    }
    else {
        like dies { my @result = checked($returned) }, qr/^Invalid (?:result tuple|success result|failure result)/;
    }
};

done_testing;
