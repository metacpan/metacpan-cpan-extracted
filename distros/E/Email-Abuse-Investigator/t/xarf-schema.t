#!/usr/bin/env perl
# t/xarf-schema.t -- check the X-ARF files against the published schemas.
#
# The schemas are copied into t/conf/xarf/ so that a test makes no network call.
# They are the published documents, unchanged:
#
#   v3: https://github.com/xarf/schema-discussion/tree/master/schemas/3
#   v4: https://github.com/xarf/xarf-spec/tree/main/schemas/v4
#
# The check needs a JSON schema validator.  When none is installed the test is
# skipped, because a validator is not a requirement of this distribution.

use strict;
use warnings;

use File::Basename qw(basename dirname);
use File::Spec;
use File::Temp qw(tempdir);
use Test::Most;

use Email::Abuse::Investigator::DMARC;

my $CONF = File::Spec->catdir(dirname(File::Spec->rel2abs($0)), 'conf', 'xarf');

my $V3_SCHEMA = File::Spec->catfile($CONF, 'v3', 'spam.schema.json');
my $V3_SHARED = File::Spec->catfile($CONF, 'v3', 'xarf_shared.schema.json');
my $V4_SCHEMA = File::Spec->catfile($CONF, 'v4', 'types', 'messaging-spam.json');
my $V4_CORE   = File::Spec->catfile($CONF, 'v4', 'xarf-core.json');

foreach my $schema ($V3_SCHEMA, $V3_SHARED, $V4_SCHEMA, $V4_CORE) {
	BAIL_OUT("Cannot find the published schema $schema") unless(-r $schema);
}

my $CONTACT = 'alerts@bandsman.co.uk';
my $FORGED  = File::Spec->catfile(dirname(File::Spec->rel2abs($0)), 'conf', 'dmarc', 'bandsman-forgeries.xml');
my $OURS    = [ '67.205.23.146', '34.201.186.177' ];

my @DIGITALOCEAN = qw(64.227.112.18 167.99.176.209 159.223.238.217 157.230.88.49 134.209.124.108 143.198.103.106);

# The validator is looked for on PATH: ajv-cli checks both schema drafts and is
# one command, so it is the one this test uses.  Another validator can be added
# here when one is needed.  The formats plugin is needed with it: the v3 schema
# says an address matches ipv4 or ipv6 and nothing else, so without the plugin
# a string matches both and the check fails for the wrong reason.
sub find_on_path {
	my ($name) = @_;

	foreach my $dir (split(/:/, $ENV{'PATH'} // '')) {
		next unless(length($dir));
		my $path = File::Spec->catfile($dir, $name);
		return $path if(-x $path);
	}

	return;
}

my $AJV = find_on_path('ajv');

plan skip_all => 'No JSON schema validator: install ajv-cli (npm install -g ajv-cli) to run this test'
	unless($AJV);

# The formats plugin sits beside the validator, so node is asked where it is
# rather than where this test happens to run.
sub formats_plugin {
	my $node = find_on_path('node');
	return unless($node);

	my $base = File::Spec->canonpath(File::Spec->catdir(dirname($AJV), File::Spec->updir()));
	my $script = qq{require.resolve("ajv-formats", { paths: ["$base"] })};

	qx{$node -e '$script' 2>&1};

	return ($? == 0) ? 1 : undef;
}

plan skip_all => 'ajv-cli is installed, but not ajv-formats: install ajv-formats (npm install -g ajv-cli ajv-formats) to run this test'
	unless(formats_plugin());

# The report, read and grouped with the one network-touching method replaced, as
# t/xarf.t does.
sub setup {
	my $dmarc = Email::Abuse::Investigator::DMARC->new(ours => $OURS);
	$dmarc->parse_report($FORGED);

	my %map;
	foreach my $ip (@DIGITALOCEAN) {
		$map{$ip} = {
			'org'     => 'DIGITALOCEAN-157-230-0-0',
			'owner'   => 'DigitalOcean',
			'rdns'    => '1453822.cloudwaysapps.com',
			'abuse'   => 'abuse@digitalocean.com',
			'country' => 'US',
			'form'    => 'https://www.digitalocean.com/company/contact/abuse',
		};
	}
	$map{'124.243.185.192'} = {
		'org' => 'Huawei Cloud', 'abuse' => 'abuse@huawei.com', 'country' => 'SG', 'rdns' => '',
	};
	$map{'202.131.237.181'} = {
		'org' => 'Mobinet LLC', 'abuse' => '', 'country' => 'MN', 'rdns' => '',
	};

	my @groups;
	{
		no warnings 'redefine';
		local *Email::Abuse::Investigator::DMARC::_lookup_contact = sub {
			my ($self, $ip) = @_;
			return $map{$ip};
		};
		@groups = $dmarc->abuse_groups();
	}

	return ($dmarc, \@groups);
}

# Run the validator, return its exit status and what it said.  A shell string is
# used so that the complaint about a file goes to the test, not to the screen.
sub validate {
	my ($spec, $schema, $reference, $file) = @_;

	my @args = ($AJV, 'validate', '--spec=' . $spec, '--strict=false', '-c', 'ajv-formats',
		'-s', $schema, '-r', $reference, '-d', $file);
	my $command = join(' ', map { quotemeta($_) } @args) . ' 2>&1';

	my $output = qx{$command};

	return ($? >> 8, $output);
}

subtest 'the v3 files match the published spam schema' => sub {
	my ($dmarc, $groups) = setup();
	my $dir = tempdir(CLEANUP => 1);

	my @files = $dmarc->xarf(
		'dir'     => $dir,
		'contact' => $CONTACT,
		'format'  => 'v3',
		'groups'  => $groups,
	);

	is(scalar(@files), 8, 'eight files to check');

	foreach my $file (@files) {
		my ($status, $output) = validate('draft7', $V3_SCHEMA, $V3_SHARED, $file);
		ok($status == 0, basename($file) . ' matches spam.schema.json') or diag($output);
	}
};

subtest 'the v4 files match the published messaging-spam schema' => sub {
	my ($dmarc, $groups) = setup();
	my $dir = tempdir(CLEANUP => 1);

	my @files = $dmarc->xarf(
		'dir'     => $dir,
		'contact' => $CONTACT,
		'format'  => 'v4',
		'groups'  => $groups,
	);

	is(scalar(@files), 8, 'eight files to check');

	foreach my $file (@files) {
		my ($status, $output) = validate('draft2020', $V4_SCHEMA, $V4_CORE, $file);
		ok($status == 0, basename($file) . ' matches messaging-spam.json') or diag($output);
	}
};

done_testing();
