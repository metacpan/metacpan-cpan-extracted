#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use JSON ();
use System::InvAndConf;
use Monitoring::Sneck::DangerNoodle::Agent;
use Monitoring::Sneck::DangerNoodle::Agent::Signing;

# Config units of areas from other distros are known job types, and are
# refused from signed templates, as the core ones are.

my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

# a area from another distro
my @planned;
{

	package Fake::Builder::Config;

	sub check_config {
		my ( $class, $config ) = @_;
		return ('jails is not a hash') if ref( $config->{jails} ) ne 'HASH';
		return ();
	}
	sub facts { return { root => 1 } }

	sub plan {
		my ( $class, %opts ) = @_;
		push( @planned, \%opts );
		my %plan = ( dry_run => $opts{dry_run}, skipped => [], steps => [], not_run => [] );
		my $list = $opts{dry_run} ? 'not_run' : 'steps';
		foreach my $jail ( sort( keys( %{ $opts{config}{jails} } ) ) ) {
			push(
				@{ $plan{$list} },
				{
					name    => 'build',
					summary => 'build ' . $jail,
					command => [ '/bin/sh', '-c', 'echo built ' . $jail ],
					env     => {}
				}
			);
		} ## end foreach my $jail ( sort( keys( %{ $opts{config}...})))
		return \%plan;
	} ## end sub plan
	sub apply { return { ok => 1 } }

	package Fake::Builder;
	our %AREA = ( configs => [ { key => 'builder', module => 'Fake::Builder::Config', after => ['zfs'] } ] );
	sub collect { return {} }

	package main;
}
$INC{$_} = __FILE__ foreach qw(Fake/Builder.pm Fake/Builder/Config.pm);
System::InvAndConf->register_area('Fake::Builder');

ok( Monitoring::Sneck::DangerNoodle::Agent::check_job_types( ['builder_config'] ), 'a known job type' );
my $template = sub {
	my (%payload) = @_;
	return {
		template_signed => {
			payload => JSON->new->canonical(1)->encode(
				{
					kind         => 'template',
					version      => 1,
					name         => 'build',
					min_interval => 0,
					not_after    => time + 600,
					job_details  => {},
					targets      => {},
					salt         => 'x',
					%payload
				}
			),
			signatures => []
		}
	};
}; ## end $template = sub
foreach my $job_type (qw(builder_config kernel_config)) {
	like(
		$error_of->(
			sub {
				Monitoring::Sneck::DangerNoodle::Agent::Signing::check_template_task(
					task => $template->( job_type => $job_type ) );
			}
		),
		qr/\A\Q$job_type\E jobs can not come from a signed template/,
		$job_type . ' refused from a template'
	);
} ## end foreach my $job_type (qw(builder_config kernel_config))
like(
	$error_of->(
		sub {
			Monitoring::Sneck::DangerNoodle::Agent::Signing::check_template_task(
				task => $template->(
					job_type    => 'multi',
					job_details => { steps => [ { job_type => 'builder_config' } ] }
				)
			);
		}
	),
	qr/\Amulti jobs with a builder_config step can not come from a signed template/,
	'as a multi step too'
);

done_testing;
