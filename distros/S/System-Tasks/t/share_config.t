#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Slurp  qw(read_file write_file);
use File::Path   qw(make_path);
use MIME::Base64 qw(encode_base64);
use System::InvAndConf::Shares::Config;
use System::Tasks::UnitConfig;
use System::Tasks;

my $U = 'System::Tasks::UnitConfig';
my $C = {
	plan   => sub { return $U->can('plan')->( unit => 'shares', @_ ) },
	report => $U->can('report'),
};

my $error_of = sub {
	my ($code) = @_;
	return eval { $code->(); 1 } ? '' : $EVAL_ERROR;
};

# reading
is( $C->{plan}->( details => {} )->{missing}, 1, 'no config' );
like( $error_of->( sub { $C->{plan}->( details => { config => [] } ) } ), qr/config is not a hash/, 'bad JSON' );
# what the library's own check says, so its wording can change
my $bad_shares = { nfs => { srv => {} } };
my $bad_shares_error
	= 'config is not valid, ' . join( ', ', System::InvAndConf::Shares::Config->check_config($bad_shares) ) . "\n";
is( $error_of->( sub { $C->{plan}->( details => { config => $bad_shares } ) } ), $bad_shares_error, 'checked' );

# planning, with facts given
my $facts = {
	os   => 'linux',
	root => 1,
	nfs  => {
		exports        => "# exports\n",
		others         => {},
		read_by_mountd => 1,
		exportfs       => 1,
		mountd_running => 0,
		filesystems    => {},
		exists         => { '/srv/data' => 1 },
		zfs            => {},
	},
};
my $plan = $C->{plan}->(
	details => { config => { nfs => { '/srv/data' => { clients => { '*' => ['ro'] } } } } },
	facts   => $facts
);
is( $plan->{error}, undef, 'planned' );
# each step by its name and what it is for, not its summary, which is the
# library's wording
is_deeply(
	[ map { $_->{name} . ' ' . ( $_->{item} // $_->{path} ) } @{ $plan->{plan}{steps} } ],
	[ 'edit /etc/exports', 'reload exportfs' ],
	'steps'
);
is( System::Tasks::plan_failed($plan), 0, 'nothing refused' );
$plan = $C->{plan}->(
	details => { config => { nfs => { '/srv/none' => { clients => { '*' => ['ro'] } } } } },
	facts   => $facts
);
is( System::Tasks::plan_failed($plan), 1, 'a missing path fails it' );
like( $C->{report}->( $plan, [] ), qr{^nfs /srv/none: is not a dir, so its export, if any, is left as it is$}m, 'refusal reported' );
$plan = $C->{plan}->(
	details => { config => { nfs => { '/srv/data' => { clients => { '*' => ['ro'] } } } }, dry_run => 1 },
	facts   => $facts
);
is(
	$C->{report}->($plan),
	"dry run, nothing was changed\nwould set the exports in /etc/exports\nwould export them via exportfs -ra\n",
	'dry run report'
);
is( $C->{report}->( { unit => 'shares', missing => 1 } ), "no shares config given, nothing to do\n", 'missing' );

# running, the file written for real, the checks stand ins
{
	my $tmp = tempdir( CLEANUP => 1 );
	make_path("$tmp/root/etc");
	write_file( "$tmp/root/etc/exports", "# exports\n" );
	local $System::InvAndConf::Util::ROOT = "$tmp/root";
	no warnings qw(redefine once);
	my $planned;
	local *System::Tasks::UnitConfig::plan = sub { return $planned };
	my $run = sub {
		return System::Tasks->new( tmp_dir => "$tmp/tmp" )->run(
			task       => { id => 9, job_type => 'share_config', job_details => {}, run_timeout => 60 },
			output_dir => "$tmp/out",
		);
	};
	my $edit = {
		name     => 'edit',
		kind     => 'nfs',
		group    => 'nfs',
		item     => '/etc/exports',
		path     => '/etc/exports',
		original => "# exports\n",
		content  => "# exports\n/srv/data *(ro)\n",
		summary  => 'set the exports in /etc/exports',
	};
	my $check = {
		name    => 'check',
		kind    => 'nfs',
		group   => 'nfs',
		summary => 'check showmount -e lists the exports',
		command => [ '/bin/sh', '-c', 'echo "Export list for localhost:"; echo "/srv/data *"' ],
		env     => {},
		expect  => ['/srv/data'],
		check   => 1,
		rerun   => [ '/bin/sh', '-c', 'echo reran' ],
	};
	my $after = {
		name    => 'reload',
		kind    => 'nfs',
		group   => 'nfs',
		summary => 'after',
		command => [ '/bin/sh', '-c', 'echo after' ],
		env     => {}
	};
	$planned
		= { dry_run => 0, missing => 0, error => undef, plan => { skipped => [], steps => [ $edit, $check, $after ] } };
	is( $run->()->{state},                  'ok',                           'done' );
	is( read_file("$tmp/root/etc/exports"), "# exports\n/srv/data *(ro)\n", 'written by the task' );
	like( read_file("$tmp/out/stdout"), qr/^after$/m, 'the rest run' );

	# the check's output lacks the path, so the file is put back
	write_file( "$tmp/root/etc/exports", "# exports\n" );
	$check->{expect} = [ '/srv/data', '/srv/other' ];
	is( $run->()->{state},                  'failed',      'a failed check fails the task' );
	is( read_file("$tmp/root/etc/exports"), "# exports\n", 'put back' );
	like( read_file("$tmp/out/stderr"), qr{not in the output: /srv/other\n.*put /etc/exports back}s, 'saying why' );
	like( read_file("$tmp/out/stdout"), qr/^reran$/m,                                                'rerun' );
	unlike( read_file("$tmp/out/stdout"), qr/^after$/m, 'the rest of the group not run' );
}

done_testing;
