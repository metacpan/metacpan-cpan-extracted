package Monitoring::Sneck::DangerNoodle::Version;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Exporter 'import';
use Monitoring::Sneck::DangerNoodle::Target qw(compile_patterns patterns_match);

our @EXPORT_OK = qw(version_compare version_filter version_matches);

=head1 NAME

Monitoring::Sneck::DangerNoodle::Version - compares package versions

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Version qw(version_compare version_filter version_matches);

    version_compare( '3.0.13', '3.0.14' );    # -1

    my $filter = version_filter('<3.0.14');
    version_matches( $filter, '3.0.13,1' );    # 1

=head1 DESCRIPTION

Package versions are compared the way dpkg does it, which gets nearly
every version from pkg, dpkg, and rpm right, but is not exact for all of
them.

An epoch, C<N:> at the start as dpkg and rpm write it, or C<,N> at the
end as pkg writes it, counts first. The rest is compared a run of digits
or non-digits at a time, digits as numbers and the rest character by
character, letters before other characters, and C<~> before even the
end, so C<1.0~rc1> comes before C<1.0>.

Gentoo's C<_alpha>, C<_beta>, C<_pre>, and C<_rc> suffixes sort after
the release here, where Portage puts them before it, so compare those
with care.

=head1 FUNCTIONS

=head2 version_compare

Returns -1, 0, or 1 as the first version is lower than, the same as, or
higher than the second.

    version_compare( '1:1.0', '2.0' );        # 1, as the epoch wins
    version_compare( '1.2.3_1', '1.2.3' );    # 1

=cut

sub version_compare {
	my ( $left, $right ) = @_;

	my ( $left_epoch,  $left_rest )  = _epoch( $left  // '' );
	my ( $right_epoch, $right_rest ) = _epoch( $right // '' );

	return $left_epoch <=> $right_epoch if $left_epoch != $right_epoch;

	return _compare_strings( $left_rest, $right_rest );
} ## end sub version_compare

=head2 version_filter

Turns a version filter into a hash ref for L</version_matches>. A filter
starting with C<< < >>, C<< <= >>, C<=>, C<< >= >>, or C<< > >> compares
against the version after it. Anything else is a pattern, a whole
version, a glob, or a regex wrapped in C</>. Returns undef for undef or
an empty string. Dies if it is not valid.

    my $filter = version_filter('>=1.1.1');

=cut

sub version_filter {
	my ($spec) = @_;

	if ( !defined($spec) ) {
		return undef;
	}
	if ( $spec eq '' ) {
		return undef;
	}
	if ( ref($spec) ) {
		die('a version filter must be a string');
	}
	if ( $spec =~ /\A(<=|>=|<|>|=)\s*(\S.*)\z/s ) {
		my $operator         = $1;
		my $compared_version = $2;
		return { op => $operator, version => $compared_version };
	}

	return { patterns => compile_patterns( [$spec], 1 ) };
} ## end sub version_filter

=head2 version_matches

Returns 1 if a version matches a filter from L</version_filter>, or the
filter is undef, otherwise 0. An undef version never matches a filter.
If a comparing filter has no epoch, the version's epoch is ignored, so
C<< <3.0.14 >> matches pkg's C<3.0.13,1>.

    version_matches( version_filter('<2'), '1.9' );    # 1

=cut

sub version_matches {
	my ( $filter, $version ) = @_;

	return 1 if !defined($filter);
	return 0 if !defined($version);
	if ( defined( $filter->{patterns} ) ) {
		return 1 if patterns_match( $filter->{patterns}, $version, 1 );
		return 0;
	}

	# Without a epoch in the filter, the package's is ignored, as people
	# rarely know it, and pkg bumps it for things like port moves.
	my $compared;
	if ( $filter->{version} =~ /\A[0-9]+:|,[0-9]+\z/ ) {
		$compared = version_compare( $version, $filter->{version} );
	} else {
		my ( $epoch, $version_rest ) = _epoch($version);
		$compared = _compare_strings( $version_rest, $filter->{version} );
	}

	my $operator = $filter->{op};
	my $matches  = 0;
	if ( $operator eq '<' ) {
		$matches = $compared < 0;
	} elsif ( $operator eq '<=' ) {
		$matches = $compared <= 0;
	} elsif ( $operator eq '=' ) {
		$matches = $compared == 0;
	} elsif ( $operator eq '>=' ) {
		$matches = $compared >= 0;
	} elsif ( $operator eq '>' ) {
		$matches = $compared > 0;
	}

	return 1 if $matches;
	return 0;
} ## end sub version_matches

# _epoch
#
# Splits the epoch off a version.
#
# Args...
#   - version :: The version.
#
# Returns a list of the epoch, 0 if none, and the rest.
#
# Example...
#   _epoch('2:1.0-1');      # ( 2, '1.0-1' )
#   _epoch('3.0.15,1');     # ( 1, '3.0.15' )
sub _epoch {
	my ($version) = @_;

	# Debian style, "2:1.0-1", with the epoch in front.
	if ( $version =~ /\A([0-9]+):(.*)\z/s ) {
		my $epoch = $1;
		my $rest  = $2;
		return ( $epoch, $rest );
	}

	# pkg style, "3.0.15,1", with the epoch at the end.
	if ( $version =~ /\A(.*),([0-9]+)\z/s ) {
		my $rest  = $1;
		my $epoch = $2;
		return ( $epoch, $rest );
	}

	return ( 0, $version );
} ## end sub _epoch

# _compare_strings
#
# Compares the parts of two versions after the epoch, the way dpkg's
# verrevcmp does.
#
# Args...
#   - left, right :: The versions.
#
# Returns -1, 0, or 1.
#
# Example...
#   _compare_strings( '1.0~rc1', '1.0' );    # -1
sub _compare_strings {
	my ( $left, $right ) = @_;

	while ( $left ne '' || $right ne '' ) {
		my ($left_text)  = $left  =~ /\A([^0-9]*)/;
		my ($right_text) = $right =~ /\A([^0-9]*)/;
		my $text_order   = _compare_text( $left_text, $right_text );
		return $text_order if $text_order;
		$left  = substr( $left,  length($left_text) );
		$right = substr( $right, length($right_text) );

		my ($left_number)  = $left  =~ /\A([0-9]*)/;
		my ($right_number) = $right =~ /\A([0-9]*)/;
		$left  = substr( $left,  length($left_number) );
		$right = substr( $right, length($right_number) );
		$left_number  =~ s/\A0+//;
		$right_number =~ s/\A0+//;
		# Leading zeros are gone, so a longer number is a bigger one. Equal
		# lengths compare as strings.
		my $number_order = length($left_number) <=> length($right_number);
		if ( $number_order == 0 ) {
			$number_order = $left_number cmp $right_number;
		}
		return $number_order if $number_order;
	} ## end while ( $left ne '' || $right ne '' )

	return 0;
} ## end sub _compare_strings

# _compare_text
#
# Compares two runs of non-digits character by character, with ~ lowest,
# then the end of the run, then letters, then everything else.
#
# Args...
#   - left, right :: The runs.
#
# Returns -1, 0, or 1.
#
# Example...
#   _compare_text( '~rc', '' );    # -1
sub _compare_text {
	my ( $left, $right ) = @_;

	my $length = length($right);
	if ( length($left) > length($right) ) {
		$length = length($left);
	}
	foreach my $position ( 0 .. $length - 1 ) {
		my $order = _char_order( substr( $left, $position, 1 ) ) <=> _char_order( substr( $right, $position, 1 ) );
		return $order if $order;
	}

	return 0;
} ## end sub _compare_text

# _char_order
#
# Gives a character its sort value for _compare_text.
#
# Args...
#   - char :: One character, or '' past the end.
#
# Returns a number, -1 for ~, 0 for the end, the character code for
# letters, and the character code plus 256 for anything else.
#
# Example...
#   _char_order('~');    # -1
sub _char_order {
	my ($char) = @_;

	return 0          if $char eq '';
	return -1         if $char eq '~';
	return ord($char) if $char =~ /[A-Za-z]/;

	return ord($char) + 256;
}

1;
