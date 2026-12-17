package System::InvAndConf::Locale::Names;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);

=head1 NAME

System::InvAndConf::Locale::Names - locale names and the variables a default locale is made of

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The variables a default locale is made of, in the order they are
# written. LC_ALL is left out, as it overrides the rest.
our @VARS = qw(LANG LC_CTYPE LC_NUMERIC LC_TIME LC_COLLATE LC_MONETARY LC_MESSAGES LC_PAPER LC_NAME
	LC_ADDRESS LC_TELEPHONE LC_MEASUREMENT LC_IDENTIFICATION LANGUAGE);
our %VARS = map { $_ => 1 } @VARS;

# The locales libc always has, which are never generated or removed.
our @BUILTIN = qw(C C.UTF-8 POSIX);

# How glibc's lower cased codesets are written, for those not just upper
# cased.
our %CODESETS = (
	utf8       => 'UTF-8',
	eucjp      => 'EUC-JP',
	euckr      => 'EUC-KR',
	euctw      => 'EUC-TW',
	koi8r      => 'KOI8-R',
	koi8t      => 'KOI8-T',
	koi8u      => 'KOI8-U',
	tis620     => 'TIS-620',
	big5hkscs  => 'BIG5-HKSCS',
	georgianps => 'GEORGIAN-PS',
);

=head1 SYNOPSIS

    use System::InvAndConf::Locale::Names;

    System::InvAndConf::Locale::Names::normalize('en_US.utf8');                  # 'en_US.UTF-8'
    System::InvAndConf::Locale::Names::same( 'en_US.utf8', 'en_US.UTF-8' );      # 1

=head1 DESCRIPTION

A locale name is C<language[_TERRITORY][.codeset][@modifier]>, such as
C<en_US.UTF-8>, C<sr_RS@latin>, or FreeBSD's C<zh_Hant_TW.UTF-8>, or
C<C> and C<POSIX>. glibc's C<locale -a> lower cases the codeset and
drops its dashes, so C<en_US.UTF-8> is listed as C<en_US.utf8>. Names
are compared with the codeset folded that way.

The variables of a default locale are C<LANG>, the C<LC_*> categories
but C<LC_ALL>, and C<LANGUAGE>, GNU gettext's colon separated list of
languages, such as C<en_US:en>.

=head1 FUNCTIONS

=head2 valid

Returns 1 if a value is a locale name, else 0.

    valid('ca_ES.UTF-8@valencia');    # 1
    valid('en_US;rm');                # 0

=cut

sub valid {
	my ($name) = @_;

	return 0 if !defined($name) || ref($name) || length($name) > 100;
	return 1 if $name =~ /\A(?:C|POSIX)(?:\.[A-Za-z0-9][A-Za-z0-9\-]*)?\z/;

	return $name
		=~ /\A[a-z]{2,3}(?:_[A-Z][a-z]{3})?(?:_[A-Z]{2}|_[0-9]{3})?(?:\.[A-Za-z0-9][A-Za-z0-9\-]*)?(?:@[A-Za-z0-9]+)?\z/
		? 1
		: 0;
} ## end sub valid

=head2 valid_language

Returns 1 if a value is a C<LANGUAGE> list, languages or locale names
split by C<:>, else 0.

    valid_language('en_US:en');    # 1

=cut

sub valid_language {
	my ($value) = @_;

	return 0 if !defined($value) || ref($value) || length($value) > 200;

	return $value =~ /\A[A-Za-z0-9_.@\-]+(?::[A-Za-z0-9_.@\-]+)*\z/ ? 1 : 0;
}

=head2 normalize

Returns a name with a codeset glibc lower cased written the usual way,
C<en_US.utf8> as C<en_US.UTF-8> and C<en_US.iso885915> as
C<en_US.ISO-8859-15>. Others are returned as given.

    normalize('de_DE.iso88591');    # 'de_DE.ISO-8859-1'

=cut

sub normalize {
	my ($name) = @_;

	return $name if !defined($name);
	return $name if $name !~ /\A([^.@]+)\.([^@]+)(@.+)?\z/;
	my ( $base, $codeset, $modifier ) = ( $1, $2, $3 // '' );
	return $name if $codeset !~ /\A[a-z0-9]+\z/;

	my $written = $CODESETS{$codeset};
	if ( !defined($written) && $codeset =~ /\Aiso8859(\d+)\z/ ) {
		$written = 'ISO-8859-' . $1;
	}
	$written //= uc($codeset);

	return $base . '.' . $written . $modifier;
} ## end sub normalize

=head2 key

Returns what names are compared by, the codeset lower cased with only
letters and digits kept.

    key('en_US.UTF-8');    # 'en_US.utf8'

=cut

sub key {
	my ($name) = @_;

	return ''    if !defined($name);
	return $name if $name !~ /\A([^.@]+)\.([^@]+)(@.+)?\z/;
	my ( $base, $codeset, $modifier ) = ( $1, $2, $3 // '' );
	$codeset = lc($codeset);
	$codeset =~ s/[^a-z0-9]//g;

	return $base . '.' . $codeset . $modifier;
} ## end sub key

=head2 same

Returns 1 if two names are the same locale, else 0.

    same( 'en_US.utf8', 'en_US.UTF-8' );    # 1

=cut

sub same {
	my ( $first, $second ) = @_;

	return 0 if !defined($first) || !defined($second);

	return key($first) eq key($second) ? 1 : 0;
}

=head2 builtin

Returns 1 if a name is one libc always has, C<C>, C<POSIX>, or
C<C.UTF-8>, else 0.

    builtin('C.utf8');    # 1

=cut

sub builtin {
	my ($name) = @_;

	foreach my $builtin (@BUILTIN) {
		return 1 if same( $name, $builtin );
	}

	return 0;
}

=head2 codeset

Returns the codeset of a name, or undef if it has none.

    codeset('en_US.UTF-8');    # 'UTF-8'

=cut

sub codeset {
	my ($name) = @_;

	return undef if !defined($name) || $name !~ /\A[^.@]+\.([^@]+)/;

	return $1;
}

=head2 same_vars

Returns 1 if two hash refs of default locale variables are the same, the
same variables, locales compared via L</same>, C<LANGUAGE> as is, else
0.

    same_vars( { LANG => 'en_US.utf8' }, { LANG => 'en_US.UTF-8' } );    # 1

=cut

sub same_vars {
	my ( $first, $second ) = @_;

	my @first_names  = sort( keys( %{ $first  // {} } ) );
	my @second_names = sort( keys( %{ $second // {} } ) );
	return 0 if join( ',', @first_names ) ne join( ',', @second_names );
	foreach my $name (@first_names) {
		if ( $name eq 'LANGUAGE' ) {
			return 0 if $first->{$name} ne $second->{$name};
			next;
		}
		return 0 if !same( $first->{$name}, $second->{$name} );
	}

	return 1;
} ## end sub same_vars

1;
