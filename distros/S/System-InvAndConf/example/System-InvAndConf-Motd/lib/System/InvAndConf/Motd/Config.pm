package System::InvAndConf::Motd::Config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                      qw(-no_match_vars);
use System::InvAndConf::Steps                    qw();
use System::InvAndConf::Util                     qw();
use System::InvAndConf::Motd::Inventory::Message qw();

=head1 NAME

System::InvAndConf::Motd::Config - setting the message of the day

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Motd::Config;

    my $plan = System::InvAndConf::Motd::Config->plan( config => { text => "Authorized use only.\n" }, dry_run => 1 );
    # { dry_run => 1, steps => [], not_run => [ { name => 'edit', path => '/etc/motd', ... } ], skipped => [] }

    my $result = System::InvAndConf::Motd::Config->apply($plan);

=head1 DESCRIPTION

The config unit that sets the motd. It gets the C<motd> key of the
config given to L<System::InvAndConf/plan>, as that is the key it is
registered under in L<System::InvAndConf::Motd>'s C<%AREA>.

Like every unit, it has four parts, each called in turn by
L<System::InvAndConf/plan> and L<System::InvAndConf/apply>...

- check_config :: Rejects a bad config before anything else is done.

- facts :: Reads what planning needs to know about the host.

- plan :: Works out the steps from the config and the facts, changing
nothing.

- apply :: Does the steps.

Planning apart from applying is what allows dry runs, and lets a
caller show the steps before any are done. It also means the edit
fails if the motd was changed between the two, rather than overwriting
someone else's change.

Nearly all of it is done by L<System::InvAndConf::Steps>, which every
built-in unit uses too, so this unit's plans have the same shape, and
its steps run and fail the same way, as theirs.

The built-in units put a header from
L<System::InvAndConf::Util/managed_header>, such as C<# Managed by
DangerNoodle, changes here are overwritten.>, in the files they write,
so someone reading the file knows edits will be overwritten. This one
doesn't, as everything in the motd is shown at login, header included.
The cost is that nothing in the file says it is managed.

=head2 Config

A hash ref of...

- text :: What the motd should say, ending in a newline. An empty string
empties the motd. Required.

=head2 Refused

The plan fails, with the reason in C<skipped>, on an OS other than
Linux or FreeBSD, as there is no motd file known for it.

=head1 METHODS

=head2 check_config

Checks a config, see L</Config>, before anything else is done with it.
Returns a list of what is wrong, empty if the config is fine.

It is a class method, as the other three are.
L<System::InvAndConf::Steps/start_plan> calls it, and dies listing the
errors if there are any. It must not die itself, even on an empty or
missing config, as it is called before anything else has been checked.
L<System::InvAndConf::Test/unit_ok> checks this.

Unknown keys are reported via L<System::InvAndConf::Util/unknown_keys>,
so the errors read the same as the built-in units'.

    my @errors = System::InvAndConf::Motd::Config->check_config( { text => 'Hi.', color => 'red' } );
    # ( 'unknown key "color", only text', 'text does not end in a newline' )

=cut

sub check_config {
	my ( $class, $config ) = @_;

	return ('it is not a hash') if ref($config) ne 'HASH';

	my @errors = System::InvAndConf::Util::unknown_keys( $config, undef, 'text' );
	if ( !defined( $config->{text} ) || ref( $config->{text} ) ) {
		push( @errors, 'text is not given' );
	} elsif ( $config->{text} ne '' && $config->{text} !~ /\n\z/ ) {
		push( @errors, 'text does not end in a newline' );
	}

	return @errors;
} ## end sub check_config

=head2 facts

Reads what L</plan> needs to know about the host. It is kept apart from
C<plan> so tests can hand C<plan> made-up facts and run on any host,
without root. Returns a hash ref of...

- os :: The OS, as C<$OSNAME> gives it.

- root :: 1 if running as root, else 0. Every unit's facts need this,
as L<System::InvAndConf::Steps/start_plan> refuses a real run without
it.

- path :: The motd file for this OS, or undef if there is none known.

- text :: What the motd says now, or undef if the file isn't there.

The file is read via L<System::InvAndConf::Util/read_raw>, which puts
C<$System::InvAndConf::Util::ROOT> in front of the path, so a test can
point it at a temp dir.

It is given every option C<plan> was, as C<start_plan> passes them on.
Only this one is used...

- os :: The OS to get the facts as if on. Default :: this system's

    my $facts = System::InvAndConf::Motd::Config->facts;
    # { os => 'linux', root => 1, path => '/etc/motd', text => "Welcome.\n" }

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my $os   = $opts{os} // $OSNAME;
	my $path = $System::InvAndConf::Motd::Inventory::Message::PATHS{$os};

	return {
		os   => $os,
		root => ( $EUID == 0 ? 1 : 0 ),
		path => $path,
		text => ( defined($path) ? System::InvAndConf::Util::read_raw($path) : undef ),
	};
} ## end sub facts

=head2 plan

Compares what the config asks for with what the host has, and returns
the steps needed to get there. Nothing is changed.

It starts with L<System::InvAndConf::Steps/start_plan>, which checks the
config via L</check_config>, gets the facts if none were given, and
dies if not root, unless this is a dry run. Dies with the reason if any
of those fail.

- config :: See L</Config>. Required.

- dry_run :: Only report what would be done. The steps go in
C<not_run> instead of C<steps>, and root is not needed.

- facts :: The hash ref from L</facts>. Read from the host if not
given.

- planned :: The plans of the units that ran before this one, given to
every unit, for one that has to build on what an earlier one will do,
such as a home dir on a dataset the zfs unit makes. This one doesn't
use them.

Returns a plan, in the form L<System::InvAndConf::Steps> describes.

The motd step comes from L<System::InvAndConf::Steps/file_step>, which
picks...

- write :: If there is no motd yet. Written with mode 0644.

- edit :: If there is one that differs. Keeps the file's mode and
owner, and keeps the text it was planned from in C<original>, so it
fails if the file no longer says that.

- nothing :: If the motd already says the right thing. The plan then
has no steps.

The step is in the C<motd> group. On FreeBSD, a C<service motd restart>
step follows it, so C</var/run/motd> is rebuilt from the template now
rather than at the next boot. It C<needs> the C<motd> group, so it is
not run if the write failed.

    my $plan = System::InvAndConf::Motd::Config->plan( config => { text => "Hi.\n" } );
    # { dry_run => 0, not_run => [], skipped => [],
    #   steps => [ { name => 'edit', kind => 'file', item => 'motd', group => 'motd', path => '/etc/motd',
    #                content => "Hi.\n", original => "Welcome.\n", summary => 'edit /etc/motd' } ] }

=cut

sub plan {
	my ( $class, %opts ) = @_;

	my ( $plan, $facts ) = System::InvAndConf::Steps::start_plan( $class, 'motd', %opts );

	# Failing, true as the last arg, as the config can not be done here,
	# rather than there being nothing to do.
	if ( !defined( $facts->{path} ) ) {
		System::InvAndConf::Steps::skip( $plan, 'motd', $facts->{os}, 'no motd known for it here', 1 );
		return $plan;
	}

	my ($file_step) = System::InvAndConf::Steps::file_step(
		path    => $facts->{path},
		current => $facts->{text},
		content => $opts{config}{text},
		item    => 'motd',
	);
	return $plan if !defined($file_step);
	$file_step->{group} = 'motd';

	my @steps = ($file_step);
	if ( $facts->{os} eq 'freebsd' ) {
		push(
			@steps,
			{
				name    => 'restart',
				kind    => 'daemon',
				item    => 'motd',
				needs   => 'motd',
				command => [ 'service', 'motd', 'restart' ],
				summary => 'rebuild /var/run/motd from ' . $facts->{path},
			}
		);
	} ## end if ( $facts->{os} eq 'freebsd' )
	System::InvAndConf::Steps::add_steps( $plan, @steps );

	return $plan;
} ## end sub plan

=head2 apply

Carries out a plan from L</plan>. All of the work is done by
L<System::InvAndConf::Steps/apply>, which takes the same options, such
as C<timeout>, and returns the same hash ref, with C<ok> set to 1 if
every step worked. Handing it off like this means writes, failures,
and output are handled the same way as in the built-in units.

Files are written under C<$System::InvAndConf::Util::ROOT>, so a test
setting it applies to a temp dir rather than the real C</etc>.

    my $result = System::InvAndConf::Motd::Config->apply( $plan, timeout => 60 );
    # { ok => 1, ... }

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	return System::InvAndConf::Steps::apply( $plan, %opts );
}

1;
