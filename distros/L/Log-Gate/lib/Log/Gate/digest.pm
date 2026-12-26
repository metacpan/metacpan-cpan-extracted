package Log::Gate::digest;

use v5.40;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so it stays off
no feature 'unicode_strings';
use parent 'Log::Gate';
use Digest::SHA      qw( hmac_sha256_hex );
use Scalar::Util     qw( refaddr );
use Log::Gate        qw( own_fields passage_fields );
use Log::Gate::Shape qw( check_hash );

our @EXPORT_OK = qw( digest_of );

=head1 NAME

Log::Gate::digest - The digest gate, putting a keyed hash of a value in its place.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    rule_gates:
      - digest: { var: USER }
      - after: { by: USER, count: 20, seconds: 600 }

=head1 DESCRIPTION

Puts a keyed hash of a found value in place of it, so a rule can still key
and count on a account or a address of mail while the brands, the tracked
records, and whatever they are kept in hold no plaintext. The
one name always comes to the one hash under the one key, so nothing that
keys on it is the worse for it. Without the key, the hash is no way back to
the name.

It reads what stands when it is asked... a offense when one has been made
above it, or the line's fields while there is none yet. Written above the
matcher it hashes the field, which the offense is then made of. Written
below, the offense's value. What a C<track> gate below it would file is
hashed as well, whether or not the offense stands, as a record is of a line
that was refused too. A offense left waiting that has been hashed already is
not hashed again when a later line completes it.

Gates of the line phase above it see the value as it was, and those below,
and every gate of the offense phase, the hash. So a gate that has to read
the name, as a C<account> gate does, needs a C<into> to keep the name
beside the hash, and a rule hashing in place what such a gate reads does
not load. Nor does one hashing a var the offenders are taken from, as those
have to be the values themselves.

The hash is the first 16 hex digits of a HMAC-SHA256 under the C<digest_key>
of the context. Hosts sharing brands have to have the one key for them to
agree, and a new key is a new hash for every value, so
what the hashes were kept under is then forgotten.

It does not keep the value out of the line it was found in, so anything that
logs the line logs the value.

A entry is told...

    - var :: The found var to hash.

    - into :: Optional. The found var the hash goes into, the C<var> being
          left as it was. With out it the C<var> is hashed where it is.

It needs the C<digest_key> of the L<context|Log::Gate/THE CONTEXT>.

=cut

my $SHAPE = {
	'required' => { 'var'  => 'string' },
	'optional' => { 'into' => 'string' },
};

=head1 METHODS

=head2 compile

Vets what the gate was told and keeps it.

    $gate->compile( $args, $where );

=cut

sub compile {
	my ( $self, $args, $where ) = @_;

	check_hash( $args, $SHAPE, $where );

	$self->{var}  = $args->{var};
	$self->{into} = $args->{into} // $args->{var};

	return;
} ## end sub compile

=head2 settle

Dies on a hash that a gate of the rule takes the offenders from, by its
L<offender_vars|Log::Gate/offender_vars>, and on a value hashed in place that
a gate has to read as it was found, by its L<plain_vars|Log::Gate/plain_vars>,
which would only ever see the hash.

    $gate->settle( \@gates, $rule );

=cut

sub settle {
	my ( $self, $gates ) = @_;

	foreach my $gate ( @{$gates} ) {
		if ( grep { $_ eq $self->{into} } $gate->offender_vars ) {
			die(      $self->{where}
					. ' hashes '
					. $self->{into}
					. ', which a '
					. $gate->{type}
					. ' names, and a offender has to be the value itself' );
		}
		if ( $self->{into} eq $self->{var} && grep { $_ eq $self->{var} } $gate->plain_vars ) {
			die(      $self->{where}
					. ' hashes '
					. $self->{var}
					. ' where it is, and the '
					. $gate->{type}
					. ' gate that reads it would only ever see the hash... give it a into' );
		}
	} ## end foreach my $gate ( @{$gates} )

	return;
} ## end sub settle

=head2 phase

Returns C<line>.

=cut

sub phase {
	return 'line';
}

=head2 needs

Returns C<digest_key>.

=cut

sub needs {
	return ('digest_key');
}

=head2 ask

Hashes the value in each offense standing, in what the line's own offense
was before a gate refused it, and in the line's fields. A gate with no key
to hash under, as one that was never bound, leaves everything as it was.
Always returns 1.

    $gate->ask($passage);

=cut

sub ask {
	my ( $self, $passage ) = @_;

	my $key = $self->{context}{digest_key};
	if ( !defined($key) ) {
		return 1;
	}

	# the one hash of data may be in more than one of the places below, and is
	# only to be hashed the once... seen holds the address of each that has been
	my %seen;
	my %not_own;
	my @targets;
	foreach my $offense ( @{ $passage->{results} // [] } ) {
		if ( defined( $offense->{digested} ) && $offense->{digested}{ $self->{into} } ) {
			# left waiting by a earlier line, this gate having been asked of it then
			$seen{ refaddr( $offense->{data} ) } = 1;
			next;
		}
		push( @targets, $offense->{data} );
		if ( !defined( $passage->{own} ) || $offense != $passage->{own} ) {
			$not_own{ refaddr( $offense->{data} ) } = 1;
		}
	} ## end foreach my $offense ( @{ $passage->{results} //...})

	# a track gate files a line whose offense was refused as well, from what it
	# was before that or from the line's fields, so those can not keep the value
	my @filed  = @{ $passage->{harvest} // [] };
	my $fields = passage_fields($passage);
	if ( defined($fields) && defined( $fields->{ $self->{var} } ) ) {
		# writes to the fields, which every rule on the line may share
		push( @filed, own_fields($passage) );
	}
	# and what a track gate above this one took them from is not to be used by
	# one below it
	delete( $passage->{sweep} );

	foreach my $data ( @targets, @filed ) {
		if ( $seen{ refaddr($data) }++ ) {
			next;
		}
		my $value = $data->{ $self->{var} };
		if ( !defined($value) || ref($value) ne '' ) {
			next;
		}
		$data->{ $self->{into} } = digest_of( $value, $key );
		# for the gates that leave the line's own offense waiting to say so of it
		if ( !$not_own{ refaddr($data) } ) {
			$passage->{digested}{ $self->{into} } = 1;
		}
	} ## end foreach my $data ( @targets, @filed )

	return 1;
} ## end sub ask

=head1 FUNCTIONS

=head2 digest_of

Returns the hash a value comes to under a key, the first 16 hex digits of
its HMAC-SHA256.

    my $hash = digest_of( 'neti', $key );    # '6a1f0c2b9e4d7a35'

=cut

sub digest_of {
	my ( $value, $key ) = @_;

	return substr( hmac_sha256_hex( $value, $key ), 0, 16 );
}

1;
