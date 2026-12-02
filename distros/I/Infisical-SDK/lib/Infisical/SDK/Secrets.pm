package Infisical::SDK::Secrets;

use Moo;
use JSON::MaybeXS   ();
use Types::Standard qw(InstanceOf);

use Infisical::SDK::Args qw(named_args);
use Infisical::SDK::Error;
use Infisical::SDK::Secret;
use Infisical::SDK::Types qw(
    Flag
    NonEmptyString
    PositiveInteger
    SecretMetadata
    SecretPath
    SecretValue
    StringList
);

use namespace::clean;

has _http => (
    init_arg => 'http',
    is       => 'ro',
    isa      => InstanceOf ['Infisical::SDK::HTTP'],
    required => 1,
);

#<<< signature tables stay aligned
my @LOCATION = (
    project_id  => NonEmptyString,
    environment => NonEmptyString,
    secret_path => SecretPath, { default => '/' },
);
#>>>

#<<< signature tables stay aligned
my @OPTIONAL_FIELDS = (
    secret_comment          => SecretValue,    { optional => 1 },
    skip_multiline_encoding => Flag,           { optional => 1 },
    tag_ids                 => StringList,     { optional => 1 },
    secret_metadata         => SecretMetadata, { optional => 1 },
);
#>>>

#<<< signature tables stay aligned
my $list_args = named_args(
    __PACKAGE__ . '->list',
    @LOCATION,
    recursive         => Flag,       { default  => 0 },
    view_secret_value => Flag,       { default  => 1 },
    tag_slugs         => StringList, { optional => 1 },
    attach_to_env     => Flag,       { default  => 0 },
);
#>>>

#<<< signature tables stay aligned
my $get_args = named_args(
    __PACKAGE__ . '->get',
    @LOCATION,
    secret_name       => NonEmptyString,
    version           => PositiveInteger, { optional => 1 },
    view_secret_value => Flag,            { default  => 1 },
);
#>>>

#<<< signature tables stay aligned
my $create_args = named_args(
    __PACKAGE__ . '->create',
    @LOCATION,
    secret_name  => NonEmptyString,
    secret_value => SecretValue,
    @OPTIONAL_FIELDS,
);
#>>>

#<<< signature tables stay aligned
my $update_args = named_args(
    __PACKAGE__ . '->update',
    @LOCATION,
    secret_name     => NonEmptyString,
    secret_value    => SecretValue,    { optional => 1 },
    new_secret_name => NonEmptyString, { optional => 1 },
    @OPTIONAL_FIELDS,
);
#>>>

#<<< signature tables stay aligned
my $delete_args = named_args(
    __PACKAGE__ . '->delete',
    @LOCATION,
    secret_name => NonEmptyString,
);
#>>>

my $BAD_LIST_RESPONSE =
      __PACKAGE__
    . '->list: the response from Infisical is not a list of secrets. '
    . 'Check that site_url points to your Infisical instance.';

sub list {
    my ( $self, @args ) = @_;
    my $args = $list_args->(@args);

    Infisical::SDK::Error::Validation->throw(
        __PACKAGE__ . '->list: attach_to_env needs view_secret_value, since hidden values cannot be exported' )
        if $args->{attach_to_env} && !$args->{view_secret_value};

    my $res = $self->_http->get(
        '/api/v4/secrets',
        query => {
            projectId              => $args->{project_id},
            environment            => $args->{environment},
            secretPath             => $args->{secret_path},
            recursive              => _query_bool( $args->{recursive} ),
            includeImports         => 'true',
            expandSecretReferences => 'true',
            viewSecretValue        => _query_bool( $args->{view_secret_value} ),
            tagSlugs               => $args->{tag_slugs} ? join( q{,}, @{ $args->{tag_slugs} } ) : undef,
        },
    );

    Infisical::SDK::Error->throw($BAD_LIST_RESPONSE) unless ref $res eq 'HASH' && ref $res->{secrets} eq 'ARRAY';

    my @secrets = map { Infisical::SDK::Secret->from_api($_) } @{ $res->{secrets} };
    @secrets = _closest_per_key( $args->{secret_path}, @secrets ) if $args->{recursive};
    push @secrets, _imported_secrets( $args->{project_id}, $res->{imports}, @secrets );

    if ( $args->{attach_to_env} ) {
        if ( my @hidden = map { $_->secret_key } grep { $_->secret_value_hidden } @secrets ) {
            Infisical::SDK::Error->throw( __PACKAGE__
                    . '->list: not exporting to %ENV because the identity cannot read the value of '
                    . join( q{, }, @hidden )
                    . '; %ENV was left unchanged' );
        }

        ## no critic (Variables::RequireLocalizedPunctuationVars)
        # The environment holds bytes, so values are exported as UTF-8 rather than Latin-1.
        for my $secret (@secrets) {
            utf8::encode( my $bytes = $secret->secret_value );
            $ENV{ $secret->secret_key } = $bytes;
        }
    }

    return @secrets;
}

sub get {
    my ( $self, @args ) = @_;
    my $args = $get_args->(@args);

    my $res = $self->_http->get(
        _secret_url( $args->{secret_name} ),
        query => {
            projectId              => $args->{project_id},
            environment            => $args->{environment},
            secretPath             => $args->{secret_path},
            type                   => 'shared',
            version                => $args->{version},
            includeImports         => 'true',
            expandSecretReferences => 'true',
            viewSecretValue        => _query_bool( $args->{view_secret_value} ),
        },
    );

    return Infisical::SDK::Secret->from_api( $res->{secret} );
}

sub create {
    my ( $self, @args ) = @_;
    my $args = $create_args->(@args);

    my $res = $self->_http->post(
        _secret_url( $args->{secret_name} ),
        json => {
            _location_body($args), _optional_fields_body($args), secretValue => $args->{secret_value},
        },
    );

    return _mutation_result( $res, $args );
}

sub update {
    my ( $self, @args ) = @_;
    my $args = $update_args->(@args);

    my %changes = (
        _optional_fields_body($args),
        _defined_pairs(
            secretValue   => $args->{secret_value},
            newSecretName => $args->{new_secret_name},
        ),
    );

    Infisical::SDK::Error::Validation->throw(
        __PACKAGE__ . '->update: nothing to update; pass secret_value, new_secret_name or another field to change' )
        unless %changes;

    my $res = $self->_http->patch( _secret_url( $args->{secret_name} ), json => { _location_body($args), %changes } );

    return _mutation_result( $res, $args );
}

sub delete {    ## no critic (Subroutines::ProhibitBuiltinHomonyms)
    my ( $self, @args ) = @_;
    my $args = $delete_args->(@args);

    my $res = $self->_http->delete( _secret_url( $args->{secret_name} ), json => { _location_body($args) } );

    return _mutation_result( $res, $args );
}

sub _secret_url {
    my ($name) = @_;
    return '/api/v4/secrets/' . Infisical::SDK::HTTP->escape_path_segment($name);
}

sub _query_bool {
    my ($value) = @_;
    return $value ? 'true' : 'false';
}

sub _json_bool {
    my ($value) = @_;
    return $value ? JSON::MaybeXS::true() : JSON::MaybeXS::false();
}

sub _defined_pairs {
    my (%pairs) = @_;
    return map { $_ => $pairs{$_} } grep { defined $pairs{$_} } keys %pairs;
}

# Only shared secrets: Infisical lets only users read or change personal
# secrets, and the SDK logs in as a machine identity.
sub _location_body {
    my ($args) = @_;
    return (
        projectId   => $args->{project_id},
        environment => $args->{environment},
        secretPath  => $args->{secret_path},
        type        => 'shared',
    );
}

sub _optional_fields_body {
    my ($args) = @_;

    my $metadata = $args->{secret_metadata}
        && [ map { { key => $_->{key}, value => $_->{value} // q{}, isEncrypted => _json_bool( $_->{is_encrypted} ), } }
        @{ $args->{secret_metadata} } ];

    return _defined_pairs(
        secretComment         => $args->{secret_comment},
        tagIds                => $args->{tag_ids},
        secretMetadata        => $metadata,
        skipMultilineEncoding => defined $args->{skip_multiline_encoding}
        ? _json_bool( $args->{skip_multiline_encoding} )
        : undef,
    );
}

sub _mutation_result {
    my ( $res, $args ) = @_;

    if ( my $approval = $res->{approval} ) {
        Infisical::SDK::Error::ApprovalRequired->throw(
            message => "Changing secret '$args->{secret_name}' requires approval; Infisical opened approval request "
                . ( $approval->{slug} // $approval->{id} // 'unknown' ),
            approval => $approval,
        );
    }

    # The response has no secretPath, so the location comes from the call.
    return Infisical::SDK::Secret->from_api(
        $res->{secret},
        project_id  => $args->{project_id},
        environment => $args->{environment},
        secret_path => $args->{secret_path},
    );
}

# A recursive listing can return the same key from several folders. Keep the
# one closest to the folder that was listed, so a value set at the top of the
# tree wins over one nested below it. Between folders at the same depth, the
# path that sorts first wins. The server returns these in no fixed order, so
# neither rule may depend on it.
sub _closest_per_key {
    my ( $root, @secrets ) = @_;

    my %winner;
    for my $index ( 0 .. $#secrets ) {
        my $key     = $secrets[$index]->secret_key;
        my $path    = $secrets[$index]->secret_path // $root;
        my $depth   = _path_depth($path);
        my $current = $winner{$key};
        $winner{$key} = [ $index, $depth, $path ]
            if !$current || $depth < $current->[1] || ( $depth == $current->[1] && $path lt $current->[2] );
    }

    my %keep = map { $_->[0] => 1 } values %winner;
    return @secrets[ grep { $keep{$_} } 0 .. $#secrets ];
}

sub _path_depth {
    my ($path) = @_;
    return scalar grep { length } split m{/}, $path;
}

# Secrets in the folder itself win over imported ones, and a later import wins
# over an earlier one, which is the order Infisical resolves a single secret in.
sub _imported_secrets {
    my ( $project_id, $imports, @local ) = @_;

    $imports //= [];
    Infisical::SDK::Error->throw($BAD_LIST_RESPONSE)
        if ref $imports ne 'ARRAY' || grep { ref $_ ne 'HASH' || ref $_->{secrets} ne 'ARRAY' } @{$imports};

    my %seen = map { $_->secret_key => 1 } @local;
    my @imported;
    for my $import ( reverse @{$imports} ) {
        for my $raw ( @{ $import->{secrets} } ) {
            my $secret = Infisical::SDK::Secret->from_api(
                $raw,
                secret_path => $import->{secretPath},
                environment => $import->{environment},
                project_id  => $project_id,
            );
            push @imported, $secret unless $seen{ $secret->secret_key }++;
        }
    }

    return @imported;
}

1;

__END__

=encoding utf8

=head1 NAME

Infisical::SDK::Secrets - Create, update, fetch, list and delete Infisical secrets

=head1 SYNOPSIS

    my $secrets = $infisical->secrets;

    my $created = $secrets->create(
        project_id   => $project_id,
        environment  => 'dev',
        secret_path  => '/backend',
        secret_name  => 'STRIPE_KEY',
        secret_value => 'sk_test_123',
    );

    my $secret = $secrets->get(
        project_id  => $project_id,
        environment => 'dev',
        secret_path => '/backend',
        secret_name => 'STRIPE_KEY',
    );

    $secrets->update(
        project_id      => $project_id,
        environment     => 'dev',
        secret_path     => '/backend',
        secret_name     => 'STRIPE_KEY',
        new_secret_name => 'STRIPE_SECRET_KEY',
        secret_value    => 'sk_test_456',
    );

    for my $secret ( $secrets->list( project_id => $project_id, environment => 'dev' ) ) {
        printf "%s=%s\n", $secret->secret_key, $secret->secret_value;
    }

    $secrets->delete(
        project_id  => $project_id,
        environment => 'dev',
        secret_path => '/backend',
        secret_name => 'STRIPE_SECRET_KEY',
    );

=head1 DESCRIPTION

The secrets client, reached through L<Infisical::SDK/secrets>. Every method
takes named arguments, either as a list or as a single hash reference, and
needs an authenticated client (see L<Infisical::SDK::Auth::UniversalAuth>).

The methods work on shared secrets only. Personal secrets need a user login,
and the SDK logs in as a machine identity. L</list> and L</get> always
replace secret references, such as C<${dev.DB_HOST}>, with the values they
point to.

Unknown arguments are rejected rather than ignored, so a typo such as
C<secretPath> fails loudly instead of silently reading the root folder.

=head2 Common arguments

=over 4

=item project_id

Required. The ID of the project.

=item environment

Required. The environment slug, such as C<dev> or C<prod>.

=item secret_path

The folder, such as C</backend/api>. Defaults to C</>.

=back

=head1 METHODS

=head2 list

    my @secrets = $infisical->secrets->list(
        project_id  => $project_id,
        environment => 'prod',
        secret_path => '/backend',
        recursive   => 1,
    );

Returns the secrets in a folder as a list of L<Infisical::SDK::Secret>
objects. In scalar context it returns how many there are.

The result is the folder's effective set of secrets, with one entry per key:

=over 4

=item * Secrets that the folder pulls in through secret imports are always
included. A secret defined in the folder itself wins over an imported one
with the same key, and a later import wins over an earlier one, which
matches how Infisical resolves a single secret.

=item * With C<recursive>, secrets in every subfolder are included too. When
the same key exists in more than one folder, the one closest to
C<secret_path> wins, so the list never holds duplicate keys. Between folders
at the same depth, the folder whose path sorts first wins, so C</app/api>
beats C</app/worker>.

=back

Arguments, besides the L</Common arguments>:

=over 4

=item recursive

Include secrets from every subfolder. Defaults to false.

=item view_secret_value

Return secret values. When false, each value is replaced by a placeholder
and L<Infisical::SDK::Secret/secret_value_hidden> is true. Defaults to true.

=item tag_slugs

An array reference of tag slugs. Only secrets with one of these tags are
returned.

=item attach_to_env

Also store each returned secret in C<%ENV>, overwriting any variable of the
same name. Values are stored as UTF-8 bytes, which is what child processes
expect to read. Child processes started afterwards inherit them. Defaults to
false. To scope the change to a block, localise C<%ENV> first:

    {
        local %ENV = %ENV;
        $infisical->secrets->list( %location, attach_to_env => 1 );
        system 'bin/migrate';
    }

Cannot be combined with a false C<view_secret_value>. If any secret comes
back with a hidden value, because the identity may describe it but not read
it, C<list> throws an L<Infisical::SDK::Error> naming those secrets and
leaves C<%ENV> unchanged, rather than exporting placeholders.

=back

=head2 get

    my $secret = $infisical->secrets->get(
        project_id  => $project_id,
        environment => 'prod',
        secret_name => 'DATABASE_URL',
    );

Fetches one secret by name and returns it as an L<Infisical::SDK::Secret>.
If the folder has no such secret, its secret imports are searched. Throws an
L<Infisical::SDK::Error::Request> with status 404 if the secret is not
found.

Arguments, besides the L</Common arguments>:

=over 4

=item secret_name

Required. The secret's name.

=item version

Fetch this version of the secret instead of the current one.

=item view_secret_value

As for L</list>. Defaults to true.

=back

=head2 create

    my $secret = $infisical->secrets->create(
        project_id     => $project_id,
        environment    => 'dev',
        secret_name    => 'API_KEY',
        secret_value   => 'abc123',
        secret_comment => 'Issued by the billing provider',
        tag_ids        => [$tag_id],
    );

Creates a secret and returns it as an L<Infisical::SDK::Secret>. Throws an
L<Infisical::SDK::Error::Request> with status 400 if the secret already
exists, and an L<Infisical::SDK::Error::ApprovalRequired> if the folder
requires approval for changes.

Infisical does not send the tags or metadata back, so C<tags> and
C<secret_metadata> on the returned secret are empty. Call L</get> for the
full secret.

Arguments, besides the L</Common arguments>:

=over 4

=item secret_name

Required. The secret's name.

=item secret_value

Required. The secret's value. May be the empty string.

=item secret_comment

A note shown alongside the secret.

=item tag_ids

An array reference of tag IDs to attach.

=item secret_metadata

An array reference of key-value pairs to attach, each a hash with C<key>,
C<value> and an optional boolean C<is_encrypted>:

    secret_metadata => [
        { key => 'owner',  value => 'payments' },
        { key => 'ticket', value => 'SEC-42', is_encrypted => 1 },
    ],

=item skip_multiline_encoding

Store a multi-line value as is rather than encoding its line breaks.

=back

=head2 update

    my $secret = $infisical->secrets->update(
        project_id   => $project_id,
        environment  => 'dev',
        secret_name  => 'API_KEY',
        secret_value => 'def456',
    );

Updates a secret and returns the new version as an
L<Infisical::SDK::Secret>. Only the fields you pass are changed; at least
one must be given. Throws an L<Infisical::SDK::Error::ApprovalRequired> if
the folder requires approval for changes.

As with L</create>, C<tags> and C<secret_metadata> on the returned secret are
empty. C<secret_value> and C<secret_comment> hold what this call sent. If the
call did not change one of them, that field is empty on the returned secret,
but Infisical keeps the stored value. Call L</get> for the full secret.

Takes the same arguments as L</create>, all optional apart from
C<secret_name> and the L</Common arguments>, plus:

=over 4

=item new_secret_name

Rename the secret.

=back

=head2 delete

    my $deleted = $infisical->secrets->delete(
        project_id  => $project_id,
        environment => 'dev',
        secret_name => 'API_KEY',
    );

Deletes a secret and returns it, as it was before the delete, as an
L<Infisical::SDK::Secret>. Throws an L<Infisical::SDK::Error::Request> with
status 404 if the folder has no such secret, and an
L<Infisical::SDK::Error::ApprovalRequired> if the folder requires approval
for changes.

A secret that the folder only gets through a secret import is not deleted:
delete it in the folder it is imported from.

If the request times out, the SDK does not retry it, because a retry after a
delete that succeeded would fail with a 404. Call L</get> to find out whether
the secret still exists.

Arguments, besides the L</Common arguments>:

=over 4

=item secret_name

Required. The secret's name.

=back

=cut
