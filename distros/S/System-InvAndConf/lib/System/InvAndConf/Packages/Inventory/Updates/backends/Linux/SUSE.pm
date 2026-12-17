package System::InvAndConf::Packages::Inventory::Updates::backends::Linux::SUSE;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Updates::backends::Linux';
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Updates::backends::Linux::SUSE - SUSE and openSUSE pending updates

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<zypper --xmlout list-updates>, without refreshing the repos.

=head1 METHODS

=head2 collect

Returns an array ref of pending updates, or undef if zypper is not
installed or fails.

=cut

sub collect {
	return undef if !defined( System::InvAndConf::Util::find_in_path('zypper') );
	my ( $output, $exit )
		= System::InvAndConf::Util::run_command_status( 'zypper', '--non-interactive', '--no-refresh', '--xmlout',
			'list-updates' );
	return undef if !defined($output);
	# 100 and 101 mean updates or security updates are available
	if ( $exit != 0 && $exit != 100 && $exit != 101 ) {
		return undef;
	}

	return parse_list_updates($output);
} ## end sub collect

=head2 parse_list_updates

Parses C<zypper --xmlout list-updates>, the C<update> elements of kind
C<package>. Returns undef if given undef.

    parse_list_updates('<update kind="package" name="curl" edition="8.9.1-1.1" edition-old="8.9.0-1.1"/>');
    # [ { name => 'curl', version => '8.9.0-1.1', new_version => '8.9.1-1.1' } ]

=cut

sub parse_list_updates {
	my ($xml) = @_;

	return undef if !defined($xml);

	my @updates;
	while ( $xml =~ /<update\s([^>]*)>/g ) {
		my $attribute_text = $1;
		my %attributes;
		while ( $attribute_text =~ /([\w-]+)="([^"]*)"/g ) {
			my $attribute_name  = $1;
			my $attribute_value = $2;
			$attributes{$attribute_name} = $attribute_value;
		}
		next if !defined( $attributes{kind} );
		next if $attributes{kind} ne 'package';
		next if !defined( $attributes{name} );
		push(
			@updates,
			{
				name        => $attributes{name},
				version     => $attributes{'edition-old'},
				new_version => $attributes{edition}
			}
		);
	} ## end while ( $xml =~ /<update\s([^>]*)>/g )

	return \@updates;
} ## end sub parse_list_updates

1;
