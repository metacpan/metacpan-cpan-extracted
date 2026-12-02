package Infisical::SDK::Secret;

use Moo;
use Types::Standard qw(ArrayRef Bool HashRef Int Maybe Str);

use Infisical::SDK::Error;

use namespace::clean;

has secret_key   => ( is => 'ro', isa => Str, required => 1 );
has secret_value => ( is => 'ro', isa => Str, default  => q{} );

has id             => ( is => 'ro', isa => Maybe [Str] );
has secret_comment => ( is => 'ro', isa => Maybe [Str] );
has secret_path    => ( is => 'ro', isa => Maybe [Str] );
has environment    => ( is => 'ro', isa => Maybe [Str] );
has project_id     => ( is => 'ro', isa => Maybe [Str] );
has version        => ( is => 'ro', isa => Maybe [Int] );
has type           => ( is => 'ro', isa => Maybe [Str] );
has rotation_id    => ( is => 'ro', isa => Maybe [Str] );
has created_at     => ( is => 'ro', isa => Maybe [Str] );
has updated_at     => ( is => 'ro', isa => Maybe [Str] );

has secret_value_hidden     => ( is => 'ro', isa => Bool, default => 0 );
has skip_multiline_encoding => ( is => 'ro', isa => Bool, default => 0 );
has is_rotated_secret       => ( is => 'ro', isa => Bool, default => 0 );

has tags            => ( is => 'ro', isa => ArrayRef [HashRef], default => sub { [] } );
has secret_metadata => ( is => 'ro', isa => ArrayRef [HashRef], default => sub { [] } );

my %STRING_FIELDS = (
    id            => 'id',
    secretKey     => 'secret_key',
    secretValue   => 'secret_value',
    secretComment => 'secret_comment',
    secretPath    => 'secret_path',
    environment   => 'environment',
    version       => 'version',
    type          => 'type',
    rotationId    => 'rotation_id',
    createdAt     => 'created_at',
    updatedAt     => 'updated_at',
);

my %BOOLEAN_FIELDS = (
    secretValueHidden     => 'secret_value_hidden',
    skipMultilineEncoding => 'skip_multiline_encoding',
    isRotatedSecret       => 'is_rotated_secret',
);

sub from_api {
    my ( $class, $data, %overrides ) = @_;

    Infisical::SDK::Error->throw( 'The response from Infisical has no secret, or the secret has no name. '
            . 'Check that site_url points to your Infisical instance.' )
        unless ref $data eq 'HASH' && defined $data->{secretKey};

    my %args;
    for my $field ( grep { defined $data->{$_} } keys %STRING_FIELDS ) {
        $args{ $STRING_FIELDS{$field} } = $data->{$field};
    }
    for my $field ( grep { defined $data->{$_} } keys %BOOLEAN_FIELDS ) {
        $args{ $BOOLEAN_FIELDS{$field} } = $data->{$field} ? 1 : 0;
    }

    my $project_id = $data->{workspace} // $data->{workspaceId} // $data->{projectId};
    $args{project_id} = $project_id if defined $project_id;

    $args{tags} = $data->{tags} if ref $data->{tags} eq 'ARRAY';
    $args{secret_metadata} =
        [ map { { key => $_->{key}, value => $_->{value}, is_encrypted => $_->{isEncrypted} ? 1 : 0 } }
            @{ $data->{secretMetadata} } ]
        if ref $data->{secretMetadata} eq 'ARRAY';

    return $class->new( %args, %overrides );
}

1;

__END__

=encoding utf8

=head1 NAME

Infisical::SDK::Secret - A secret returned by Infisical

=head1 SYNOPSIS

    my $secret = $infisical->secrets->get(%args);

    say $secret->secret_key;      # DATABASE_URL
    say $secret->secret_value;    # postgres://...
    say $secret->secret_path;     # /backend
    say $secret->version;         # 3

=head1 DESCRIPTION

A value object for one secret, with read-only accessors. The methods in
L<Infisical::SDK::Secrets> return these instead of raw API hashes.

Accessor names follow the Infisical API field names in C<snake_case>, so
C<secretKey> becomes C<secret_key> and so on.

=head1 ATTRIBUTES

=head2 secret_key

The secret's name.

=head2 secret_value

The secret's value. When the identity may only describe the secret, or the
request set C<view_secret_value> to false, this holds a placeholder and
L</secret_value_hidden> is true.

=head2 secret_value_hidden

True when L</secret_value> is a placeholder rather than the real value.

=head2 secret_path

The folder the secret lives in. For a secret pulled in through a secret
import, the folder it was imported from.

=head2 environment

The environment slug, such as C<dev>. For an imported secret, the
environment it was imported from.

=head2 project_id

The ID of the project that owns the secret.

=head2 id, version, type, secret_comment, created_at, updated_at

The secret's ID, version number, type (C<shared> or C<personal>), comment,
and ISO 8601 timestamps.

=head2 skip_multiline_encoding

=head2 is_rotated_secret, rotation_id

=head2 tags

An array reference of tag hashes (C<id>, C<slug>, C<color>, C<name>).

=head2 secret_metadata

An array reference of C<< { key => ..., value => ..., is_encrypted => ... } >>
hashes.

=head1 METHODS

=head2 from_api

    my $secret = Infisical::SDK::Secret->from_api( \%api_hash, %overrides );

Builds a secret from an API response hash. C<%overrides> sets attributes
that replace the values in the hash. Throws an L<Infisical::SDK::Error> when
the hash is missing or has no C<secretKey>. Used internally.

=cut
