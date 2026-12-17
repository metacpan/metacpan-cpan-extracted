#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Slurp  qw(read_file write_file);
use MIME::Base64 qw(encode_base64);
use System::Tasks::Type::boot_config;
use System::InvAndConf::Boot::Config;
use System::Tasks;

my $C = 'System::Tasks::Type::boot_config';

my $error_of = sub {
	my ($code) = @_;
	return eval { $code->(); 1 } ? '' : $EVAL_ERROR;
};

# reading
is( $C->can('plan')->( details => {} )->{missing}, 1, 'no config' );
like( $error_of->( sub { $C->can('plan')->( details => { config => [] } ) } ), qr/config is not a hash/, 'bad JSON' );
# what the library's own check says, so its wording can change
my $bad_boot = { grub => { GRUB_CMDLINE_LINUX => 'x' } };
is( $error_of->( sub { $C->can('plan')->( details => { config => $bad_boot } ) } ),
	'config is not valid, ' . join( ', ', System::InvAndConf::Boot::Config->check_config($bad_boot) ) . "\n",
	'checked' );

# planning, with facts given
my $grub_text = qq{GRUB_DEFAULT=0\nGRUB_TIMEOUT=5\nGRUB_CMDLINE_LINUX_DEFAULT="quiet"\nGRUB_CMDLINE_LINUX=""\n};
my $facts     = {
	os     => 'linux',
	root   => 1,
	loader => 'grub',
	grub   => { text => $grub_text, dropins => {}, mkconfig => ['update-grub'], bls => undef },
};
my $plan = $C->can('plan')->(
	details => {
		config => { kernel_params => { set => { mitigations => 'off' } }, grub => { GRUB_TIMEOUT => 3 } }
	},
	facts => $facts,
);
is( $plan->{error}, undef, 'planned' );
is_deeply( [ map { $_->{summary} } @{ $plan->{plan}{steps} } ],
	[ 'set GRUB_CMDLINE_LINUX_DEFAULT, GRUB_TIMEOUT in /etc/default/grub', 'make grub.cfg again' ], 'steps' );
is( System::Tasks::plan_failed($plan), 0, 'nothing refused' );
$plan = $C->can('plan')
	->( details => { config => { kernel_params => { set => { init => '/bin/sh' } } } }, facts => $facts );
is( System::Tasks::plan_failed($plan), 1, 'init refused without allow_boot_params' );
like( $C->can('report')->( $plan, [] ), qr/^kernel_param init: can keep the host from booting/m, 'refusal reported' );
$plan = $C->can('plan')->(
	details => {
		config  => { kernel_params => { set => { init => '/bin/sh' } }, allow_boot_params => 1 },
		dry_run => 1
	},
	facts => $facts,
);
is( System::Tasks::plan_failed($plan), 0, 'init with allow_boot_params' );
is(
	$C->can('report')->($plan),
	"dry run, nothing was changed\nwould set GRUB_CMDLINE_LINUX_DEFAULT in /etc/default/grub\nwould make grub.cfg again\n",
	'dry run report, no reboot line'
);
is( $C->can('report')->( { missing => 1 } ), "no boot config given, nothing to do\n", 'missing' );

# systemd-boot
my $sd_facts = {
	os           => 'linux',
	root         => 1,
	loader       => 'systemd-boot',
	systemd_boot => {
		esp            => '/efi',
		entries        => [ { path => '/efi/loader/entries/a.conf', text => "title A\noptions root=UUID=x\n" } ],
		uki            => [],
		kernel_cmdline => "root=UUID=x\n",
		proc_cmdline   => 'root=UUID=x',
		machine_id     => undef,
		loader_conf    => "timeout 5\n",
		efi_vars       => {},
	},
};
$plan = $C->can('plan')->(
	details => { config => { kernel_params => { flags => ['quiet'] }, systemd_boot => { timeout => 3 } } },
	facts   => $sd_facts,
);
is_deeply(
	[ map { $_->{summary} } @{ $plan->{plan}{steps} } ],
	[
		'set the kernel params in /etc/kernel/cmdline',
		'set the kernel params in /efi/loader/entries/a.conf',
		'set timeout in /efi/loader/loader.conf',
	],
	'systemd-boot steps'
);
$plan = $C->can('plan')->( details => { config => { grub => { GRUB_TIMEOUT => 3 } } }, facts => $sd_facts );
is( System::Tasks::plan_failed($plan), 1, 'grub on systemd-boot refused' );

# running, the edit for real against a fake root
{
	my $tmp = tempdir( CLEANUP => 1 );
	mkdir("$tmp/root");
	mkdir("$tmp/root/etc");
	mkdir("$tmp/root/etc/default");
	write_file( "$tmp/root/etc/default/grub", $grub_text );
	local $System::InvAndConf::Util::ROOT = "$tmp/root";
	no warnings qw(redefine once);
	my $planned;
	local *System::Tasks::Type::boot_config::plan = sub { return $planned };
	my $run = sub {
		return System::Tasks->new( tmp_dir => "$tmp/tmp" )->run(
			task       => { id => 7, job_type => 'boot_config', job_details => {}, run_timeout => 60 },
			output_dir => "$tmp/out",
		);
	};
	my $edit = {
		name     => 'edit',
		kind     => 'file',
		group    => '/etc/default/grub',
		path     => '/etc/default/grub',
		original => $grub_text,
		content  =>
			qq{GRUB_DEFAULT=0\nGRUB_TIMEOUT="3"\nGRUB_CMDLINE_LINUX_DEFAULT="quiet"\nGRUB_CMDLINE_LINUX=""\n},
		summary => 'set GRUB_TIMEOUT in /etc/default/grub',
	};
	my $mkconfig = {
		name    => 'mkconfig',
		needs   => ['/etc/default/grub'],
		summary => 'make grub.cfg again',
		command => [ '/bin/sh', '-c', 'echo made' ],
		env     => {}
	};
	$planned = { dry_run => 0, missing => 0, error => undef, plan => { skipped => [], steps => [ $edit, $mkconfig ] } };
	my $result = $run->();
	is( $result->{state}, 'ok', 'done' );
	like( read_file("$tmp/root/etc/default/grub"), qr/^GRUB_TIMEOUT="3"$/m, 'file edited by the task' );
	my $stdout = read_file("$tmp/out/stdout");
	like( $stdout, qr/^made$/m,                                     'grub.cfg made again' );
	like( $stdout, qr/^a reboot is needed for it to take effect$/m, 'says a reboot is needed' );

	# the file changed since the plan, so grub.cfg is not made again
	$result = $run->();
	is( $result->{state}, 'failed', 'a failed edit fails the task' );
	$stdout = read_file("$tmp/out/stdout");
	unlike( $stdout, qr/^made$/m, 'grub.cfg not made again after a failed edit' );
	# why is the library's to say, but it names the file
	like( read_file("$tmp/out/stderr"), qr{\Q/etc/default/grub\E}, 'saying why' );
}

done_testing;
