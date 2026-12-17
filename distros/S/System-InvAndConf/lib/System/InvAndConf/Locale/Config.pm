package System::InvAndConf::Locale::Config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                          qw(-no_match_vars);
use System::InvAndConf::Util                         qw();
use System::InvAndConf::Target                       qw();
use System::InvAndConf::OSRelease                    qw();
use System::InvAndConf::Locale::Names                qw();
use System::InvAndConf::Locale::Families             qw();
use System::InvAndConf::Locale::Inventory::Default   qw();
use System::InvAndConf::Locale::Inventory::Available qw();
use System::InvAndConf::Steps                        qw();

=head1 NAME

System::InvAndConf::Locale::Config - setting the default locale and which locales there are up

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The list of locales locale-gen makes.
our $LOCALE_GEN = '/etc/locale.gen';

# The locales glibc can make, and their charsets.
our $SUPPORTED = '/usr/share/i18n/SUPPORTED';

# How many names a skipped item lists before saying how many more.
our $MAX_NAMES = 5;

=head1 SYNOPSIS

    use System::InvAndConf::Locale::Config;

    my @errors = System::InvAndConf::Locale::Config->check_config($config);
    my $plan   = System::InvAndConf::Locale::Config->plan(
        config => {
            default   => { LANG => 'en_US.UTF-8', LC_TIME => 'en_GB.UTF-8' },
            available => [ 'en_US.UTF-8', 'en_GB.UTF-8' ],
        },
    );
    my $result = System::InvAndConf::Locale::Config->apply($plan);

    # a FreeBSD jail, by its name and root
    my $jail_plan = System::InvAndConf::Locale::Config->plan(
        config => $config,
        target => { jail => 'www', root => '/jails/www' },
    );

=head1 DESCRIPTION

Sets the default locale and which locales are there up as a config says.
L</plan> works out the steps from what is there now, changing nothing,
and L</apply> does them. A caller may also do them itself, files via
L<System::InvAndConf::Steps/apply_file_step> and commands with C<env>, as an agent does.

The targets are the host and, on FreeBSD, a running jail, given by its
name and root. A jail's files are written from the host. A file there
reached through a symlink inside the jail is refused. Only C<cap_mkdb>
is run inside it, via C<jexec>, as run from the host it would follow a
symlink the jail made of C<login.conf.db>.

=head2 Config

A hash ref of...

- default :: Hash ref of C<LANG>, the C<LC_*> categories but C<LC_ALL>,
and C<LANGUAGE> to their values. Exact, so those not given are removed.

- available :: Array ref of locales to add.

- remove :: Array ref of locales to remove. C<C>, C<POSIX>, and
C<C.UTF-8> can not be, nor one C<default> uses.

- available_exact :: If true, every locale not in C<available> is
removed too, except for C<C>, C<POSIX>, C<C.UTF-8>, and those the default
uses. Not with C<remove>.

- exclude_jails :: Array ref of jail names left alone, or C<*> for all.
Not used here, but checked, as it is for the caller.

Anything left out is left alone.

=head2 Default Locale

- FreeBSD :: The C<default> class of C</etc/login.conf>, C<lang> and
C<charset> from C<LANG>, the rest in its C<setenv>, its other settings
kept. Then C<cap_mkdb>.

- Where systemd runs :: C<localectl set-locale>, which writes
C</etc/default/locale> on Debian and Ubuntu, and C</etc/locale.conf>
elsewhere. Clearing it all writes the file.

- Otherwise :: The file from
L<System::InvAndConf::Locale::Inventory::Default/default_file>, the
lines setting the variables replaced, others kept. On Gentoo, then
C<env-update>.

Only new logins and services started after see it. Nothing is
restarted.

=head2 Locales

- Debian, Ubuntu, Arch, and Gentoo :: Uncommented or added to
C</etc/locale.gen>, with the charset from
C</usr/share/i18n/SUPPORTED>, or commented out to remove, then
C<locale-gen>. Removing is refused with Debian's C<locales-all>.

- RHEL and kin :: Refused, as each language is a C<glibc-langpack>
package, installed or removed via
L<System::InvAndConf::Packages::Config>.

- SUSE :: Refused, as C<glibc-locale> has them all.

- Alpine :: Nothing to add, as musl takes any name, and removing is
refused.

- FreeBSD :: Nothing to add, as the base system has them all, so one
not in C</usr/share/locale> is refused, as is removing.

What each family does is set in L<System::InvAndConf::Locale::Families>.

A refused locale fails the plan. A default needing a locale that is not
there and will not be is refused too, and the default left as is.

Commands are run without a shell, with C<LC_ALL=C> and a PATH including
the sbin dirs. Doing anything but planning needs root. Paths go through
L<System::InvAndConf::Util/root_path>, for tests.

=head1 METHODS

=head2 check_config

Checks a config, see L</Config>. Returns a list of what is wrong, empty
if it is fine.

    my @errors = System::InvAndConf::Locale::Config->check_config( { default => { LC_ALL => 'C' } } );
    # ( 'default can not set LC_ALL, as it overrides the rest' )

=cut

sub check_config {
	my ( $class, $config ) = @_;

	return ('it is not a hash') if ref($config) ne 'HASH';

	my @errors;
	push(
		@errors,
		System::InvAndConf::Util::unknown_keys(
			$config, undef, qw(default available remove available_exact exclude_jails)
		)
	);

	my $default = $config->{default};
	my %default_uses;
	if ( defined($default) && ref($default) ne 'HASH' ) {
		push( @errors, 'default is not a hash of LANG, LC_*, and LANGUAGE to locales' );
	} elsif ( defined($default) ) {
		foreach my $name ( sort( keys( %{$default} ) ) ) {
			my $value = $default->{$name};
			if ( $name eq 'LC_ALL' ) {
				push( @errors, 'default can not set LC_ALL, as it overrides the rest' );
			} elsif ( !$System::InvAndConf::Locale::Names::VARS{$name} ) {
				push( @errors, 'default "' . $name . '" is not LANG, LANGUAGE, or an LC_ category' );
			} elsif ( $name eq 'LANGUAGE' ) {
				push( @errors,
					'default LANGUAGE "' . ( $value // '' ) . '" is not a list of languages, such as en_US:en' )
					if !System::InvAndConf::Locale::Names::valid_language($value);
			} elsif ( !System::InvAndConf::Locale::Names::valid($value) ) {
				push( @errors,
					'default ' . $name . ' "' . ( $value // '' ) . '" is not a locale name, such as en_US.UTF-8' );
			} else {
				$default_uses{ System::InvAndConf::Locale::Names::key($value) } = 1;
			}
		} ## end foreach my $name ( sort( keys( %{$default} ) ) )
	} ## end elsif ( defined($default) )

	my %listed;
	foreach my $list (qw(available remove)) {
		next if !exists( $config->{$list} );
		if ( ref( $config->{$list} ) ne 'ARRAY' ) {
			push( @errors, $list . ' is not an array of locale names' );
			next;
		}
		my %seen;
		foreach my $name ( @{ $config->{$list} } ) {
			if ( !System::InvAndConf::Locale::Names::valid($name) ) {
				push( @errors, $list . ' "' . ( $name // '' ) . '" is not a locale name, such as en_US.UTF-8' );
				next;
			}
			my $key = System::InvAndConf::Locale::Names::key($name);
			if ( $seen{$key}++ ) {
				push( @errors, $list . ' lists ' . $name . ' twice' );
				next;
			}
			if ( $list eq 'remove' ) {
				if ( System::InvAndConf::Locale::Names::builtin($name) ) {
					push( @errors, 'remove can not remove ' . $name . ', as libc always has it' );
				} elsif ( $default_uses{$key} ) {
					push( @errors, 'remove lists ' . $name . ', which default uses' );
				} elsif ( $listed{$key} ) {
					push( @errors, $name . ' is in both available and remove' );
				}
			}
			$listed{$key} = 1;
		} ## end foreach my $name ( @{ $config->{$list} } )
	} ## end foreach my $list (qw(available remove))

	if ( !System::InvAndConf::Util::is_flag( $config->{available_exact} ) ) {
		push( @errors, 'available_exact is not true or false' );
	} elsif ( $config->{available_exact} && ref( $config->{remove} ) eq 'ARRAY' && @{ $config->{remove} } ) {
		push( @errors, 'remove can not be used with available_exact, which removes all not in available' );
	}

	if ( exists( $config->{exclude_jails} ) ) {
		my $exclude = $config->{exclude_jails};
		if ( ref($exclude) ne 'ARRAY' ) {
			push( @errors, 'exclude_jails is not an array of jail names, or "*" for all' );
		} else {
			foreach my $jail ( @{$exclude} ) {
				next if defined($jail) && !ref($jail) && $jail eq '*';
				push( @errors, 'exclude_jails "' . ( $jail // '' ) . '" is not a jail name' )
					if !System::InvAndConf::Util::valid_jail_name($jail);
			}
		}
	} ## end if ( exists( $config->{exclude_jails} ) )

	return @errors;
} ## end sub check_config

=head2 facts

Finds what L</plan> needs. Dies if a jail is given on Linux, without a
root, or with a name that is not valid, or if the file its default
locale is read from, such as C<login.conf>, is reached through a symlink
inside it.

Takes C<os>, as C<$OSNAME>, defaulting to this system's, and C<target>,
see L<System::InvAndConf::Target>, nothing for the host, or a FreeBSD
C<jail> with its C<root>.

Returns a hash ref of...

- os :: The OS.

- root :: True if running as root.

- jail, target_root :: The jail's name and root.

- systemd :: True if systemd runs, never for a jail.

- family :: As from L<System::InvAndConf::OSRelease/family>.

- default :: As from
L<System::InvAndConf::Locale::Inventory::Default/collect>, plus
C<text>, the file as is, undef if not there.

- available :: As from
L<System::InvAndConf::Locale::Inventory::Available/collect>.

- locale_gen :: For the families using C<locale-gen>, a hash ref of
C<path> and C<text>.

- supported :: As from L</parse_supported>.

- locales_all :: 1 on Debian if the C<locales-all> package is
installed, which makes every locale there whatever C<locale.gen> says,
else 0.

- tools :: C<locale-gen>, C<localectl>, C<env-update>, and C<cap_mkdb>
to their paths, or undef.

    my $facts = System::InvAndConf::Locale::Config->facts( target => { jail => 'www', root => '/jails/www' } );

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my $os     = $opts{os} // $OSNAME;
	my $target = System::InvAndConf::Target::normalize( $opts{target}, qw(root jail) );
	my $jail   = $target->{jail};
	my $root   = $target->{root} // '';
	if ( defined($jail) ) {
		die("jails are only managed on FreeBSD\n")             if $os ne 'freebsd';
		die( 'the root of jail ' . $jail . " is not known\n" ) if $root eq '';
	}

	my $systemd
		= ( !defined($jail) && $os eq 'linux' && -d System::InvAndConf::Util::root_path('/run/systemd/system') )
		? 1
		: 0;
	my $family;
	if ( $os eq 'linux' && $root eq '' ) {
		$family = System::InvAndConf::OSRelease::family( $os, System::InvAndConf::OSRelease::read_os_release() );
	}
	my $default = System::InvAndConf::Locale::Inventory::Default->collect(
		os      => $os,
		family  => $family,
		systemd => $systemd,
		root    => $root
	);
	die( $default->{error} . "\n" ) if defined( $default->{error} );
	$default->{text} = System::InvAndConf::Util::read_raw( $default->{source}, $root );

	my %facts = (
		os          => $os,
		root        => ( $EUID == 0 ? 1 : 0 ),
		jail        => $jail,
		target_root => $root,
		systemd     => $systemd,
		family      => $family,
		default     => $default,
		available   => System::InvAndConf::Locale::Inventory::Available->collect( os => $os, root => $root ),
		locale_gen  => undef,
		supported   => {},
		locales_all => 0,
		tools       =>
			{ map { $_ => System::InvAndConf::Util::find_in_path($_) } qw(locale-gen localectl env-update cap_mkdb) },
	);
	my $how = System::InvAndConf::Locale::Families::lookup( $os, $family );
	if ( $how->{locale_gen} ) {
		$facts{locale_gen} = { path => $LOCALE_GEN, text => System::InvAndConf::Util::read_raw($LOCALE_GEN) };
		$facts{supported}  = parse_supported( System::InvAndConf::Util::read_raw($SUPPORTED) );
		$facts{locales_all}
			= ( defined( $how->{locales_all} ) && -e System::InvAndConf::Util::root_path( $how->{locales_all} ) )
			? 1
			: 0;
	}

	return \%facts;
} ## end sub facts

=head2 plan

Works out how to set a target up as a config says. Nothing is changed.
Dies saying why if it can not be done at all, such as a config that is
not valid.

- config :: See L</Config>. Required.

- target :: As for L</facts>. Default :: the host

- dry_run :: Only say what would be done. The steps are put in
C<not_run>. Dry runs do not need root.

- facts :: The hash ref from L</facts>, found if not given.

- the options of L</facts> :: Such as C<os>. Used to find the facts when
C<facts> is not given.

Returns a hash ref of...

- dry_run :: As given.

- skipped :: See L<System::InvAndConf::Steps/DESCRIPTION>.
C<kind> is C<available> or C<default>.

- steps :: See L<System::InvAndConf::Steps/DESCRIPTION>.
Files are C<write> or C<edit> steps, their C<path> as
seen from the host. In a jail they also have C<root>, and C<relative>,
the path inside it.

- not_run :: For a dry run, the steps.

    my $plan = System::InvAndConf::Locale::Config->plan( config => { default => { LANG => 'C.UTF-8' } } );

=cut

sub plan {
	my ( $class, %opts ) = @_;

	my ( $plan, $facts ) = System::InvAndConf::Steps::start_plan( $class, 'locale', %opts );
	my $config = $opts{config};
	my %state  = ( plan => $plan, facts => $facts, steps => {}, will_have => {} );
	_plan_available( \%state, $config );
	_plan_default( \%state, $config->{default} ) if defined( $config->{default} );

	foreach my $group (qw(available default after)) {
		# a failure stops the rest, as later steps build on earlier ones
		$_->{group} = 'locale' foreach @{ $state{steps}{$group} // [] };
		System::InvAndConf::Steps::add_steps( $plan, @{ $state{steps}{$group} // [] } );
	}

	return $plan;
} ## end sub plan

=head2 apply

Does the steps of a plan via L<System::InvAndConf::Steps/apply>, taking
the same options and returning the same. The steps are all in the
C<locale> group, so a failure stops the rest, as later steps build on
earlier ones, such as a default needing its locale made.

    my $result = System::InvAndConf::Locale::Config->apply( $plan, timeout => 300 );

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	return System::InvAndConf::Steps::apply( $plan, %opts );
}

=head1 FUNCTIONS

=head2 excluded

Returns 1 if a config's C<exclude_jails> leaves a jail alone, else 0.

    excluded( { exclude_jails => ['*'] }, 'www' );    # 1

=cut

sub excluded {
	my ( $config, $jail ) = @_;

	foreach my $excluded ( @{ $config->{exclude_jails} // [] } ) {
		return 1 if $excluded eq '*' || $excluded eq $jail;
	}

	return 0;
}

=head2 parse_supported

Parses C</usr/share/i18n/SUPPORTED>, lines of a locale and its charset,
into a hash ref of keys, as from L<System::InvAndConf::Locale::Names/key>,
to hash refs of C<name> and C<charset>.

    parse_supported("en_US.UTF-8 UTF-8\nen_US ISO-8859-1\n");
    # { 'en_US.utf8' => { name => 'en_US.UTF-8', charset => 'UTF-8' }, en_US => { name => 'en_US', charset => 'ISO-8859-1' } }

=cut

sub parse_supported {
	my ($text) = @_;

	my %supported;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A\s*(\S+)\s+([A-Za-z0-9_\-]+)\s*\z/;
		my ( $name, $charset ) = ( $1, $2 );
		next if !System::InvAndConf::Locale::Names::valid($name);
		$supported{ System::InvAndConf::Locale::Names::key($name) } //= { name => $name, charset => $charset };
	}

	return \%supported;
} ## end sub parse_supported

=head2 parse_locale_gen

Parses a C</etc/locale.gen>, lines of a locale and its charset,
commented out with C<#> if not made. Returns an array ref of hash refs of
C<line>, its index, C<name>, C<charset>, and C<active>, 1 if not
commented out. Comments that are not a locale and charset are left out.

    parse_locale_gen("# en_GB.UTF-8 UTF-8\nen_US.UTF-8 UTF-8\n");
    # [ { line => 0, name => 'en_GB.UTF-8', charset => 'UTF-8', active => 0 },
    #   { line => 1, name => 'en_US.UTF-8', charset => 'UTF-8', active => 1 } ]

=cut

sub parse_locale_gen {
	my ($text) = @_;

	my @entries;
	my @lines = split( /\n/, $text // '' );
	foreach my $index ( 0 .. $#lines ) {
		next if $lines[$index] !~ /\A\s*(#\s*)?(\S+)\s+([A-Za-z0-9_\-]+)\s*\z/;
		my ( $comment, $name, $charset ) = ( $1, $2, $3 );
		next if !System::InvAndConf::Locale::Names::valid($name);
		push( @entries,
			{ line => $index, name => $name, charset => $charset, active => ( defined($comment) ? 0 : 1 ) } );
	}

	return \@entries;
} ## end sub parse_locale_gen

=head2 edit_locale_gen

Returns a C</etc/locale.gen> with locales added, the first commented out
line of each uncommented, or else C<NAME CHARSET> added at the end, and
others commented out.

- add :: Array ref of hash refs of C<name> and C<charset>, the charset
only needed if it is not there commented out.

- remove :: Array ref of names.

    edit_locale_gen( "# en_GB.UTF-8 UTF-8\nen_US.UTF-8 UTF-8\n", add => [ { name => 'en_GB.UTF-8' } ], remove => ['en_US.UTF-8'] );
    # "en_GB.UTF-8 UTF-8\n# en_US.UTF-8 UTF-8\n"

=cut

sub edit_locale_gen {
	my ( $text, %opts ) = @_;

	my @lines = split( /\n/, $text // '', -1 );
	pop(@lines) if @lines && $lines[-1] eq '';
	my %remove = map { System::InvAndConf::Locale::Names::key($_)           => 1 } @{ $opts{remove} // [] };
	my %add    = map { System::InvAndConf::Locale::Names::key( $_->{name} ) => $_ } @{ $opts{add}   // [] };

	my %done;
	foreach my $entry ( @{ parse_locale_gen($text) } ) {
		my $key = System::InvAndConf::Locale::Names::key( $entry->{name} );
		if ( $entry->{active} ) {
			if ( $remove{$key} ) {
				$lines[ $entry->{line} ] = '# ' . $lines[ $entry->{line} ];
			} else {
				$done{$key} = 1;
			}
			next;
		}
		next if !$add{$key} || $done{$key};
		$lines[ $entry->{line} ] =~ s/\A\s*#\s*//;
		$done{$key} = 1;
	} ## end foreach my $entry ( @{ parse_locale_gen($text) ...})
	foreach my $added ( @{ $opts{add} // [] } ) {
		my $key = System::InvAndConf::Locale::Names::key( $added->{name} );
		next if $done{$key}++;
		push( @lines, $added->{name} . ' ' . $added->{charset} );
	}

	return join( '', map { $_ . "\n" } @lines );
} ## end sub edit_locale_gen

=head2 replace_env

Returns a file of C<NAME=value> lines with those setting a locale
variable replaced by those given, where the first was, or at the end.
Other lines are kept.

- export :: Write C<export NAME=value>, for a shell profile.

    replace_env( "# set by hand\nLANG=C\nLC_TIME=C\n", { LANG => 'en_US.UTF-8' } );
    # "# set by hand\nLANG=en_US.UTF-8\n"

=cut

sub replace_env {
	my ( $text, $vars, %opts ) = @_;

	my @lines = split( /\n/, $text // '', -1 );
	pop(@lines) if @lines && $lines[-1] eq '';
	my $prefix = $opts{export} ? 'export ' : '';
	my @new    = map { $prefix . $_ . '=' . $vars->{$_} }
		grep { exists( $vars->{$_} ) } @System::InvAndConf::Locale::Names::VARS;

	my @kept;
	my $placed = 0;
	foreach my $line (@lines) {
		if ( $line =~ /\A\s*(?:export\s+)?([A-Z_]+)=/ && $System::InvAndConf::Locale::Names::VARS{$1} ) {
			push( @kept, @new ) if !$placed;
			$placed = 1;
			next;
		}
		push( @kept, $line );
	}
	push( @kept, @new ) if !$placed;

	return join( '', map { $_ . "\n" } @kept );
} ## end sub replace_env

=head2 edit_login_conf

Returns a C<login.conf> with its C<default> class setting a default
locale, or undef if it has no C<default> class. Its C<lang> and
C<charset> are taken out and its C<setenv> has the locale variables
taken out, then C<lang> is set from C<LANG>, C<charset> from its
codeset, and the rest added to the first C<setenv>, or a new one. The
class's other settings and lines are kept as written.

    edit_login_conf( "default:\\\n\t:charset=UTF-8:\\\n\t:lang=C.UTF-8:\n", { LANG => 'en_US.UTF-8' } );
    # "default:\\\n\t:lang=en_US.UTF-8:\\\n\t:charset=UTF-8:\n"

=cut

sub edit_login_conf {
	my ( $text, $vars ) = @_;

	my $entry = System::InvAndConf::Locale::Inventory::Default::login_conf_entry( $text, 'default' );
	return undef if !defined($entry);
	my @lines = @{ $entry->{lines} };
	my ( $first, $last ) = ( $entry->{first}, $entry->{last} );

	my $lang    = $vars->{LANG};
	my $charset = defined($lang) ? System::InvAndConf::Locale::Names::codeset($lang) : undef;
	my @setenv  = map { $_ . '=' . $vars->{$_} }
		grep { $_ ne 'LANG' && exists( $vars->{$_} ) } @System::InvAndConf::Locale::Names::VARS;

	my %caps_of_line;
	push( @{ $caps_of_line{ $_->{line} } }, $_ ) foreach @{ $entry->{caps} };
	my $setenv_done = 0;
	my @entry_lines;
	foreach my $index ( $first .. $last ) {
		( my $body = $lines[$index] ) =~ s/\\\z//;
		my $changed = 0;
		my @fields;
		foreach my $cap ( @{ $caps_of_line{$index} // [] } ) {
			( my $field = $cap->{field} ) =~ s/\A\s+|\s+\z//g;
			if ( $cap->{name} eq 'lang' || $cap->{name} eq 'charset' ) {
				$changed = 1;
				next;
			}
			if ( $cap->{name} eq 'setenv' && !$setenv_done ) {
				$setenv_done = 1;
				my @settings = grep { !( /\A([A-Z_]+)=/ && $System::InvAndConf::Locale::Names::VARS{$1} ) }
					System::InvAndConf::Locale::Inventory::Default::split_setenv( $cap->{value} );
				push( @settings, @setenv );
				my $new_field = 'setenv=' . join( ',', @settings );
				$changed = 1 if !@settings || $new_field ne $field;
				push( @fields, $new_field ) if @settings;
				next;
			} ## end if ( $cap->{name} eq 'setenv' && !$setenv_done)
			push( @fields, $field );
		} ## end foreach my $cap ( @{ $caps_of_line{$index} // [...]})
		if ( !$changed ) {
			push( @entry_lines, $body );
			next;
		}
		if ( $index == $first ) {
			my ($names) = $body =~ /\A([^:]*)/;
			push( @entry_lines, $names . ':' . join( '', map { $_ . ':' } @fields ) );
			next;
		}
		next if !@fields;
		my ($indent) = $body =~ /\A(\s*)/;
		push( @entry_lines, $indent . ':' . join( ':', @fields ) . ':' );
	} ## end foreach my $index ( $first .. $last )

	my @added;
	push( @added, 'lang=' . $lang )                  if defined($lang);
	push( @added, 'charset=' . $charset )            if defined($charset);
	push( @added, 'setenv=' . join( ',', @setenv ) ) if !$setenv_done && @setenv;
	splice( @entry_lines, 1, 0, map { "\t:" . $_ . ':' } @added );
	foreach my $index ( 0 .. $#entry_lines - 1 ) {
		$entry_lines[$index] .= '\\';
	}

	my @new = ( @lines[ 0 .. $first - 1 ], @entry_lines, @lines[ $last + 1 .. $#lines ] );

	return join( '', map { $_ . "\n" } @new );
} ## end sub edit_login_conf

# _plan_available
#
# Plans the locales added and removed, for plan, and notes in the state's
# will_have which are there once the plan is done.
#
# Args...
#   - state :: The planning state hash ref, as plan makes it, of plan,
#     facts, steps, a hash ref of step groups to array refs of steps, and
#     will_have, a hash ref of locale keys to names.
#   - config :: The config hash ref.
#
# Returns nothing. Adds to the steps, the plan's skipped, and will_have.
#
# Example...
#   _plan_available( \%state, { available => ['en_GB.UTF-8'] } );
sub _plan_available {
	my ( $state, $config ) = @_;

	my $facts = $state->{facts};
	my $how   = System::InvAndConf::Locale::Families::lookup( $facts->{os}, $facts->{family} );
	my $known = defined( $facts->{available} );
	my %have  = map { System::InvAndConf::Locale::Names::key($_) => $_ } @{ $facts->{available} // [] };
	$state->{will_have} = {%have};

	my $gen    = $facts->{locale_gen};
	my @active = defined($gen) ? grep { $_->{active} } @{ parse_locale_gen( $gen->{text} ) } : ();
	my %active = map                  { System::InvAndConf::Locale::Names::key( $_->{name} ) => $_->{name} } @active;

	# What is kept even when available is exact: those listed, and those
	# the default uses, or will.
	my %keep         = map { System::InvAndConf::Locale::Names::key($_) => 1 } @{ $config->{available} // [] };
	my $default_vars = $config->{default} // $facts->{default}{vars} // {};
	foreach my $name ( grep { $_ ne 'LANGUAGE' } keys( %{$default_vars} ) ) {
		$keep{ System::InvAndConf::Locale::Names::key( $default_vars->{$name} ) } = 1;
	}

	my @add = grep {
		!System::InvAndConf::Locale::Names::builtin($_) && !$have{ System::InvAndConf::Locale::Names::key($_) }
	} @{ $config->{available} // [] };
	@add = () if $how->{any_name};

	my @remove;
	if ( $config->{available_exact} ) {
		my %seen;
		foreach my $name ( @{ $facts->{available} // [] }, map { $_->{name} } @active ) {
			my $key = System::InvAndConf::Locale::Names::key($name);
			next if $seen{$key}++ || $keep{$key} || System::InvAndConf::Locale::Names::builtin($name);
			push( @remove, $name );
		}
		@remove = sort(@remove);
	} else {
		foreach my $name ( @{ $config->{remove} // [] } ) {
			my $key = System::InvAndConf::Locale::Names::key($name);
			next if !$have{$key} && !$active{$key};
			if ( $keep{$key} ) {
				System::InvAndConf::Steps::skip( $state->{plan}, 'available', $name,
					'the default uses it, so it is left', 0 );
				next;
			}
			push( @remove, $have{$key} // $active{$key} );
		} ## end foreach my $name ( @{ $config->{remove} // [] })
	} ## end else [ if ( $config->{available_exact} ) ]
	return if !@add && !@remove;

	if ( $how->{locale_gen} ) {
		_plan_locale_gen( $state, \@add, \@remove, \%active );
		return;
	}

	my ( $add_why, $remove_why ) = @{$how}{qw(add_why remove_why)};
	if ( !$known && !$how->{any_name} ) {
		$add_why = sub { 'can not tell which locales are there' };
	}
	$add_why    //= sub { 'can not tell how to add locales here' };
	$remove_why //= 'can not tell how to remove locales here';
	System::InvAndConf::Steps::skip( $state->{plan}, 'available', $_,              $add_why->($_), 1 ) foreach @add;
	System::InvAndConf::Steps::skip( $state->{plan}, 'available', _names(@remove), $remove_why,    1 ) if @remove;

	return;
} ## end sub _plan_available

# _plan_locale_gen
#
# Plans the locales added and removed via /etc/locale.gen and
# locale-gen, for _plan_available.
#
# Args...
#   - state :: The planning state hash ref.
#   - add :: Array ref of the names to add, those not there.
#   - remove :: Array ref of the names to remove.
#   - active :: Hash ref of the keys of those not commented out in
#     /etc/locale.gen to their names.
#
# Returns nothing. Adds to the steps, the plan's skipped, and will_have.
#
# Example...
#   _plan_locale_gen( \%state, ['en_GB.UTF-8'], [], { 'en_US.utf8' => 'en_US.UTF-8' } );
sub _plan_locale_gen {
	my ( $state, $add, $remove, $active ) = @_;

	my $facts  = $state->{facts};
	my $how    = System::InvAndConf::Locale::Families::lookup( $facts->{os}, $facts->{family} );
	my $gen    = $facts->{locale_gen};
	my @add    = @{$add};
	my @remove = @{$remove};
	if ( !defined( $facts->{tools}{'locale-gen'} ) ) {
		System::InvAndConf::Steps::skip(
			$state->{plan},
			'available',
			_names( @add, @remove ),
			'locale-gen is not installed'
				. (
					defined( $how->{locale_gen_package} )
					? ', install ' . $how->{locale_gen_package} . ' via System::InvAndConf::Packages::Config'
					: ''
				),
			1
		);
		return;
	} ## end if ( !defined( $facts->{tools}{'locale-gen'...}))
	if ( @remove && $facts->{locales_all} ) {
		System::InvAndConf::Steps::skip(
			$state->{plan},
			'available',
			_names(@remove),
			'locales-all is installed, so locale.gen does not decide what is there, remove it via System::InvAndConf::Packages::Config',
			1
		);
		@remove = ();
	} ## end if ( @remove && $facts->{locales_all} )

	my %commented = map { System::InvAndConf::Locale::Names::key( $_->{name} ) => $_ }
		grep { !$_->{active} } @{ parse_locale_gen( $gen->{text} ) };
	my @entries;
	foreach my $name (@add) {
		my $key = System::InvAndConf::Locale::Names::key($name);
		if ( $active->{$key} || $commented{$key} ) {
			push( @entries, { name => $active->{$key} // $commented{$key}{name} } );
			next;
		}
		my $supported = $facts->{supported}{$key};
		if ( !defined($supported) ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'available', $name,
				'not in ' . $SUPPORTED . ', so glibc can not make it here', 1 );
			next;
		}
		push( @entries, $supported );
	} ## end foreach my $name (@add)
	return if !@entries && !@remove;

	my $text    = $gen->{text} // '';
	my $content = edit_locale_gen( $text, add => \@entries, remove => \@remove );
	my @what;
	push( @what, 'add ' . _names( map { $_->{name} } @entries ) ) if @entries;
	push( @what, 'remove ' . _names(@remove) )                    if @remove;
	my $item = join( ', ', @what );
	if ( $content ne $text ) {
		my %extra = ( kind => 'available', item => $item, summary => join( ' and ', @what ) . ' in ' . $gen->{path} );
		push(
			@{ $state->{steps}{available} },
			map { +{ %{$_}, %extra } } System::InvAndConf::Steps::file_step(
				path    => $gen->{path},
				current => $gen->{text},
				content => $content
			)
		);
	} ## end if ( $content ne $text )
	push(
		@{ $state->{steps}{available} },
		{
			name    => 'locale-gen',
			kind    => 'available',
			item    => $item,
			summary => ( $content ne $text ? 'make the locales in ' . $gen->{path} : $item . ' via locale-gen' ),
			command => ['locale-gen'],
		}
	);

	$state->{will_have}{ System::InvAndConf::Locale::Names::key( $_->{name} ) } = $_->{name} foreach @entries;
	delete( $state->{will_have}{ System::InvAndConf::Locale::Names::key($_) } ) foreach @remove;

	return;
} ## end sub _plan_locale_gen

# _plan_default
#
# Plans the default locale, for plan.
#
# Args...
#   - state :: The planning state hash ref, will_have as _plan_available
#     left it.
#   - wanted :: Hash ref of the variables wanted, exactly.
#
# Returns nothing. Adds to the steps and the plan's skipped.
#
# Example...
#   _plan_default( \%state, { LANG => 'en_US.UTF-8' } );
sub _plan_default {
	my ( $state, $wanted ) = @_;

	my $facts   = $state->{facts};
	my $default = $facts->{default};
	return if System::InvAndConf::Locale::Names::same_vars( $default->{vars}, $wanted );

	my $how = System::InvAndConf::Locale::Families::lookup( $facts->{os}, $facts->{family} );
	if ( !$how->{any_name} ) {
		my @missing;
		foreach
			my $name ( grep { exists( $wanted->{$_} ) && $_ ne 'LANGUAGE' } @System::InvAndConf::Locale::Names::VARS )
		{
			my $value = $wanted->{$name};
			next if System::InvAndConf::Locale::Names::builtin($value);
			next if $state->{will_have}{ System::InvAndConf::Locale::Names::key($value) };
			push( @missing, $name . ' ' . $value );
		}
		if (@missing) {
			System::InvAndConf::Steps::skip(
				$state->{plan},
				'default',
				join( ', ', @missing ),
				defined( $facts->{available} )
				? 'not there, add it to available'
				: 'can not tell which locales are there',
				1
			);
			return;
		} ## end if (@missing)
	} ## end if ( !$how->{any_name} )

	my @assignments
		= map { $_ . '=' . $wanted->{$_} } grep { exists( $wanted->{$_} ) } @System::InvAndConf::Locale::Names::VARS;
	my $summary = @assignments ? 'set the default locale to ' . join( ', ', @assignments ) : 'clear the default locale';
	my $root    = $facts->{target_root} // '';
	my $path    = $root . $default->{source};
	my %file    = (
		kind => 'default',
		item => 'default',
		path => $path,
		( $root ne '' ? ( root => $root, relative => $default->{source} ) : () ),
	);

	if ( $facts->{os} eq 'freebsd' ) {
		my $content = edit_login_conf( $default->{text}, $wanted );
		if ( !defined($content) ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'default', 'default',
				defined( $default->{text} ) ? $path . ' has no default class' : 'no ' . $path, 1 );
			return;
		}
		push(
			@{ $state->{steps}{default} },
			{ %file, name => 'edit', original => $default->{text}, content => $content, summary => $summary }
		);
		# In a jail, run inside it, as cap_mkdb opens login.conf.db following
		# symlinks, and one there could point at a host file.
		my @cap_mkdb
			= defined( $facts->{jail} )
			? ( 'jexec', $facts->{jail}, 'cap_mkdb', $default->{source} )
			: ( 'cap_mkdb', $path );
		push(
			@{ $state->{steps}{after} },
			{
				name    => 'cap_mkdb',
				kind    => 'default',
				item    => 'default',
				summary => 'rebuild ' . $path . '.db',
				command => \@cap_mkdb,
			}
		);
		return;
	} ## end if ( $facts->{os} eq 'freebsd' )

	if ( $facts->{systemd} && @assignments && defined( $facts->{tools}{localectl} ) ) {
		push(
			@{ $state->{steps}{default} },
			{
				name    => 'localectl',
				kind    => 'default',
				item    => 'default',
				summary => $summary,
				command => [ 'localectl', 'set-locale', @assignments ],
			}
		);
		return;
	} ## end if ( $facts->{systemd} && @assignments && ...)

	my $content = replace_env( $default->{text}, $wanted, export => ( $how->{export} ? 1 : 0 ) );
	push(
		@{ $state->{steps}{default} },
		map { +{ %{$_}, %file, summary => $summary } }
			System::InvAndConf::Steps::file_step( path => $path, current => $default->{text}, content => $content )
	);
	if ( $default->{source} eq '/etc/env.d/02locale' ) {
		push(
			@{ $state->{steps}{after} },
			{
				name    => 'env-update',
				kind    => 'default',
				item    => 'default',
				summary => 'update the environment from /etc/env.d',
				command => ['env-update'],
			}
		);
	} ## end if ( $default->{source} eq '/etc/env.d/02locale')

	return;
} ## end sub _plan_default

# _names
#
# Lists names for a skipped item or summary, the first few then how many
# more.
#
# Args...
#   - names :: The names.
#
# Returns them comma separated, after $MAX_NAMES saying how many more.
#
# Example...
#   _names(qw(a b c d e f g));    # 'a, b, c, d, e, and 2 more'
sub _names {
	my (@names) = @_;

	return join( ', ', @names ) if @names <= $MAX_NAMES;

	return join( ', ', @names[ 0 .. $MAX_NAMES - 1 ] ) . ', and ' . ( @names - $MAX_NAMES ) . ' more';
}

1;
