package Monitoring::Sneck::DangerNoodle::Names;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Exporter 'import';

our @EXPORT_OK = qw(valid_name parse_full_name full_name strip_error);

=head1 NAME

Monitoring::Sneck::DangerNoodle::Names - validates and handles slug, group, and instance names

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Names qw(valid_name parse_full_name full_name);

    valid_name('web-01') or die 'bad name';

    my ( $slug, $group, $instance ) = parse_full_name('www:web:web-01');

    my $name = full_name( 'www', 'web', 'web-01' );

=head1 NAME RULES

Slug, group, and instance names follow the same rules.

- Only A-Z, a-z, 0-9, _, ., and - are allowed.

- No more than one - or . in a row, so C<a--b>, C<a..b>, C<a.-b>, and
C<a-.b> are all invalid.

- May not start or end with _, ., or -.

The full name of an instance is C<$slug:$group:$instance>.

=head1 FUNCTIONS

=head2 valid_name

Returns 1 if the name is valid, otherwise 0.

    valid_name('web-01') or die 'bad name';

=cut

sub valid_name {
	my ($name) = @_;

	return 0 if !defined($name) || ref($name);
	return 0 if $name !~ /\A[A-Za-z0-9](?:[A-Za-z0-9_.\-]*[A-Za-z0-9])?\z/;
	return 0 if $name =~ /[.\-]{2}/;
	return 1;
}

=head2 parse_full_name

Splits a full name into slug, group, and instance. Dies if it is not
three valid names separated by C<:>.

    my ( $slug, $group, $instance ) = parse_full_name('www:web:web-01');

=cut

sub parse_full_name {
	my ($full_name) = @_;

	if ( !defined($full_name) ) {
		die('no full name specified');
	}

	my @parts = split( /:/, $full_name, -1 );
	if ( $#parts != 2 ) {
		die( '"' . $full_name . '" is not in the form $slug:$group:$instance' );
	}

	foreach my $part (@parts) {
		if ( !valid_name($part) ) {
			die( '"' . $full_name . '" contains the invalid name "' . $part . '"' );
		}
	}

	return @parts;
} ## end sub parse_full_name

=head2 full_name

Joins slug, group, and instance into a full name.

    my $name = full_name( 'www', 'web', 'web-01' );

=cut

sub full_name {
	my ( $slug, $group, $instance ) = @_;

	return join( ':', $slug, $group, $instance );
}

=head2 strip_error

Turns a caught error into a short message for a user, a report, or a
list of problems. Stringifies it, removes the trailing C<at FILE line
N.> that die adds, and removes trailing newlines. Returns the result as
a plain string.

- error :: The error, normally C<$EVAL_ERROR>, a string or an exception
object that stringifies.

- dbic_prefix :: If true, also removes a leading C<{UNKNOWN}: >, which
L<DBIx::Class> adds to errors thrown inside C<txn_do>. Default :: false

    strip_error("bad thing at /usr/share/perl5/Foo.pm line 4.\n");    # 'bad thing'
    strip_error( "{UNKNOWN}: bad thing at lib/X.pm line 4.\n", dbic_prefix => 1 );    # 'bad thing'

=cut

sub strip_error {
	my ( $error, %opts ) = @_;

	$error = "$error";
	if ( $opts{dbic_prefix} ) {
		$error =~ s/\A\{UNKNOWN\}:\s*//;
	}
	$error =~ s/\s+at\s+\S+\s+line\s+\d+\.?\s*\z//s;
	$error =~ s/\n+\z//;

	return $error;
} ## end sub strip_error

1;
