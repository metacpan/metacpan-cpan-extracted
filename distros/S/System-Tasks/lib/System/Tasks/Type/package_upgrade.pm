package System::Tasks::Type::package_upgrade;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use System::Tasks::Type::package ();

=head1 NAME

System::Tasks::Type::package_upgrade - package_upgrade tasks, upgrading packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $result = $tasks->run(
        task       => { id => 4, job_type => 'package_upgrade', job_details => { packages => ['openssl'] } },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

A package task whose action is always C<upgrade>, see
L<System::Tasks::Type::package>.

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	return System::Tasks::Type::package->run_action( $tasks, $task, $out, $opts, 'upgrade' );
}

1;
