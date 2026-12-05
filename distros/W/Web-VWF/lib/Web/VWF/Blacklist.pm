package Web::VWF::Blacklist;

# Which countries may not use the site.
#
# This list used to be written out three times, in page.fcgi for CGI::ACL, in
# Web::VWF::Allow and in Web::VWF::Display, and the copies had drifted apart (Display
# was missing BY, UA and XH).  All three now ask this module.  Sites can set
# their own list with blacklist_countries in the configuration file.

use strict;
use warnings;

use Carp qw(croak);
use Params::Get;
use Params::Validate::Strict;
use Readonly;

use version; our $VERSION = version->declare('0.005.0');

# Used when the configuration file has no blacklist_countries entry
Readonly my @DEFAULT_COUNTRIES => qw(
	BY MD RU CN BR UY TR MA VE SA CY CO MX IN RS PK UA XH
);

# ISO 3166-1 alpha-2 (plus the user-assigned XA-XZ range), any case
Readonly my $COUNTRY_CODE => qr/\A[A-Za-z]{2}\z/;

=encoding utf8

=head1 NAME

Web::VWF::Blacklist - Country-based access control for VWF pages

=head1 VERSION

Version 0.005.0

=head1 DESCRIPTION

Holds the list of countries whose clients are refused: the site's
C<blacklist_countries> setting, or a default list.

=head1 SYNOPSIS

	use Web::VWF::Blacklist;

	my $bl = Web::VWF::Blacklist->new(countries => $config->{blacklist_countries});
	if($bl->is_blocked($lingua->country())) { ... }

=head1 METHODS

=head2 new

Purpose: build a blacklist.

Args: C<countries> (optional) - an arrayref of two-letter country codes, a
comma/space separated string, or a hashref whose values are codes or arrayrefs of
codes, which is what XML child elements give.  An empty hashref blocks nobody.
Defaults to the built-in list.

Returns: a C<Web::VWF::Blacklist>.

Side Effects: none.  Each object has its own list, so two objects never
affect one another.

Usage:

	my $bl = Web::VWF::Blacklist->new(countries => [qw(CN RU)]);

=head3 EXAMPLE

	my $bl = Web::VWF::Blacklist->new();			# built-in list
	my $strict = Web::VWF::Blacklist->new(countries => 'CN, RU');

=head3 API SPECIFICATION

=head4 INPUT

	{
		countries => { type => [ 'arrayref', 'hashref', 'string' ], optional => 1 },
	}

=head4 OUTPUT

	{ type => 'object', isa => 'Web::VWF::Blacklist' }

=head3 MESSAGES

	+--------------------------------+------------------------------+-----------------------+
	| Message                        | Meaning                      | Resolution            |
	+--------------------------------+------------------------------+-----------------------+
	| Invalid country code 'X' in    | An entry is not two letters  | Fix the configuration |
	|   the blacklist                |                              |                       |
	+--------------------------------+------------------------------+-----------------------+

=head3 FORMAL SPECIFICATION

	CC == { c : seq LETTER | #c = 2 }
	Blacklist ≙ [ blocked : ℙ CC | ∀ c : blocked • c = upper(c) ]

	New
	  Blacklist'
	  countries? : seq CC
	  ─────────
	  blocked' = { c : ran countries? • upper(c) }

=cut

sub new
{
	my $class = shift;

	my $args = Params::Validate::Strict::validate_strict({
		schema => { countries => { type => ['arrayref', 'hashref', 'string'], optional => 1 } },
		input => Params::Get::get_params(undef, \@_) || {},
	});

	# Depending on the file format, the configuration file gives a list, a string
	# such as "CN, RU", or from XML a hash with one child element per value
	# (empty for an empty element), so accept them all
	my $countries = $args->{countries} // [@DEFAULT_COUNTRIES];
	if(ref($countries) eq 'HASH') {
		$countries = [map { ref($_) eq 'ARRAY' ? @{$_} : $_ } values %{$countries}];
	} elsif(!ref($countries)) {
		$countries = [split /[\s,]+/, $countries];
	}

	my %blocked;
	foreach my $code(grep { length } @{$countries}) {
		croak("Invalid country code '$code' in the blacklist") if($code !~ $COUNTRY_CODE);
		$blocked{uc $code} = 1;
	}

	return bless { blocked => \%blocked }, $class;
}

=head2 is_blocked

Purpose: is this country blacklisted?

Args: a two-letter country code, any case.  C<undef> or an empty string
(GeoIP could not place the client) is never blocked, so a lookup failure
does not lock everyone out.

Returns: 1 or 0.

Side Effects: none.

Usage:

	print "Go away\n" if $bl->is_blocked('cn');

=head3 EXAMPLE

	my $bl = Web::VWF::Blacklist->new(countries => ['CN']);
	$bl->is_blocked('cn');	# 1
	$bl->is_blocked('GB');	# 0
	$bl->is_blocked(undef);	# 0

=head3 API SPECIFICATION

=head4 INPUT

	{ country => { type => 'string', optional => 1, position => 0 } }

=head4 OUTPUT

	{ type => 'boolean' }

=head3 MESSAGES

None.

=head3 FORMAL SPECIFICATION

	IsBlocked
	  ΞBlacklist
	  c? : CC ∪ {⊥} ; r! : 𝔹
	  ─────────
	  r! ⇔ (c? ≠ ⊥ ∧ upper(c?) ∈ blocked)

=cut

sub is_blocked
{
	my ($self, $country) = @_;

	return (defined($country) && $self->{blocked}{uc $country}) ? 1 : 0;
}

=head2 countries

Purpose: the blocked countries, for CGI::ACL's C<deny_country>.

Args: none.

Returns: an arrayref of upper-case codes, sorted.

Side Effects: none.

Usage:

	$acl->deny_country(country => $bl->countries());

=head3 EXAMPLE

	Web::VWF::Blacklist->new(countries => 'ru cn')->countries();	# ['CN', 'RU']

=head3 API SPECIFICATION

=head4 INPUT

	{}

=head4 OUTPUT

	{ type => 'arrayref', element_type => 'string' }

=head3 MESSAGES

None.

=head3 FORMAL SPECIFICATION

	Countries
	  ΞBlacklist
	  r! : seq CC
	  ─────────
	  ran r! = blocked ∧ r! is sorted

=cut

sub countries
{
	my $self = shift;

	return [sort keys %{$self->{blocked}}];
}

=head1 LIMITATIONS

Country is only as good as the GeoIP database: VPNs, proxies and stale
databases all defeat it.  It is a noise filter, not a security boundary.

=cut

1;

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=head1 LICENCE AND COPYRIGHT

Copyright 2010-2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.

=cut
