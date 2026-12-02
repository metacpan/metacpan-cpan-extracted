package Test::Infisical;

use strict;
use warnings;

use Exporter qw(import);
use JSON::PP ();

use Infisical::SDK;

our @EXPORT_OK = qw(mock_sdk json_response error_response network_error secret_payload);

my $JSON = JSON::PP->new->utf8->canonical;

sub mock_sdk {
    my (@responses) = @_;
    my $ua          = Test::Infisical::MockUA->new(@responses);
    my $sdk         = Infisical::SDK->new( site_url => 'https://infisical.test', ua => $ua );
    $sdk->_http->access_token('test-token');
    return ( $sdk, $ua );
}

sub json_response {
    my ( $status, $data, %headers ) = @_;
    return {
        status  => $status,
        success => $status >= 200 && $status < 300 ? 1    : q{},
        reason  => $status == 200                  ? 'OK' : 'Error',
        headers => { 'content-type' => 'application/json', map { lc($_) => $headers{$_} } keys %headers },
        content => defined $data ? $JSON->encode($data) : q{},
    };
}

sub error_response {
    my ( $status, $message, %extra ) = @_;
    return json_response( $status, { statusCode => $status, message => $message, error => 'Error', %extra } );
}

sub network_error {
    my ($reason) = @_;
    return { status => 599, success => q{}, reason => 'Internal Exception', headers => {}, content => "$reason\n" };
}

sub secret_payload {
    my (%overrides) = @_;
    return {
        id                    => 'sec-1',
        _id                   => 'sec-1',
        workspace             => 'proj-1',
        environment           => 'dev',
        version               => 1,
        type                  => 'shared',
        secretKey             => 'API_KEY',
        secretValue           => 'abc123',
        secretComment         => q{},
        secretPath            => '/',
        secretValueHidden     => JSON::PP::false,
        skipMultilineEncoding => JSON::PP::false,
        createdAt             => '2026-11-25T00:00:00.000Z',
        updatedAt             => '2026-11-25T00:00:00.000Z',
        tags                  => [],
        %overrides,
    };
}

package Test::Infisical::MockUA;

use strict;
use warnings;

my $DECODER = JSON::PP->new->utf8;

sub new {
    my ( $class, @responses ) = @_;
    return bless { responses => [@responses], requests => [] }, $class;
}

sub request {
    my ( $self, $method, $url, $options ) = @_;

    my ( $path, $query_string ) = split /\?/, $url, 2;
    my %query;
    for my $pair ( split /&/, $query_string // q{} ) {
        my ( $key, $value ) = map { my $s = $_ // q{}; $s =~ tr/+/ /; $s =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ge; $s }
            split /=/, $pair, 2;
        $query{$key} = $value;
    }

    push @{ $self->{requests} },
        {
        method  => $method,
        url     => $url,
        path    => $path,
        query   => \%query,
        headers => { %{ $options->{headers} || {} } },
        content => $options->{content},
        json    => defined $options->{content} ? $DECODER->decode( $options->{content} ) : undef,
        };

    my $response = shift @{ $self->{responses} } or die "No response queued for $method $url\n";
    return $response;
}

sub requests     { return @{ $_[0]{requests} } }
sub last_request { return $_[0]{requests}[-1] }
sub pending      { return scalar @{ $_[0]{responses} } }

1;
