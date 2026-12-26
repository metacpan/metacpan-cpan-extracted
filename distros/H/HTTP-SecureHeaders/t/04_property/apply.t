use Test2::V0;
use Test2::Require::Module 'Test2::Tools::FastCheck';
use Test2::Require::Module 'HTTP::Headers';
use Test2::Require::Module 'HTTP::Headers::Fast';
use Test2::Require::Module 'Plack::Util';

use Test2::Tools::FastCheck;
use HTTP::Headers;
use HTTP::Headers::Fast;
use Plack::Util;
use HTTP::SecureHeaders;

my %HTTP_FIELD = %HTTP::SecureHeaders::HTTP_FIELD_MAP;
my %DEFAULT    = %HTTP::SecureHeaders::DEFAULT_HEADERS;
my $OPT_OUT    = HTTP::SecureHeaders::OPT_OUT;

my %VALUES = (
    referrer_policy  => [ 'no-referrer', 'origin', 'unsafe-url' ],
    x_frame_options  => [ 'SAMEORIGIN', 'DENY' ],
    x_xss_protection => [ '0', '1', '1; mode=block' ],
);

# Given to the constructor: a value, undef to disable the header, or nothing to get the default value
my $args = fc->record(
    { map { $_ => fc->option(fc->constant_from(@{$VALUES{$_}})) } keys %VALUES },
    required_keys => [],
);

# Already set by the application
my $already_set = fc->record(
    {
        'Content-Type' => fc->constant('text/html'),
        map { $HTTP_FIELD{$_} => fc->constant_from('set by the application', $OPT_OUT) } keys %VALUES,
    },
    required_keys => [],
);

# Each one returns the headers to give to `apply`, and a function listing what is sent
my %IMPLEMENTATION = (
    'HTTP::Headers' => sub {
        my $headers = HTTP::Headers->new(@_);
        return $headers, sub { [ $headers->flatten ] };
    },
    'HTTP::Headers::Fast' => sub {
        my $headers = HTTP::Headers::Fast->new(@_);
        return $headers, sub { $headers->psgi_flatten };
    },
    'Plack::Util::headers' => sub {
        my $data = [@_];
        return Plack::Util::headers($data), sub { $data };
    },
);

sub expected_headers {
    my ($args, $already_set) = @_;

    my %all = map { $HTTP_FIELD{$_} => $DEFAULT{$_} } keys %HTTP_FIELD;
    $all{$HTTP_FIELD{$_}} = $args->{$_} for keys %$args;
    %all = (%all, %$already_set);

    return { map { $_ => $all{$_} } grep { defined $all{$_} && $all{$_} ne $OPT_OUT } keys %all };
}

for my $class (sort keys %IMPLEMENTATION) {
    property "$class: only the expected headers are sent" => [ $args, $already_set ], sub {
        my ($args, $already_set) = @_;

        my ($headers, $list) = $IMPLEMENTATION{$class}->(%$already_set);
        HTTP::SecureHeaders->new(%$args)->apply($headers);

        my @sent     = @{$list->()};
        my $expected = expected_headers($args, $already_set);
        is +{@sent}, $expected;
        is scalar(@sent), 2 * keys %$expected, 'each header is sent once';
    };
}

done_testing;
