package System::InvAndConf::Packages::Names;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Type';
use POSIX                                                 qw();
use System::InvAndConf::Packages::Target                  qw();
use System::InvAndConf::Target                            qw();
use System::InvAndConf::Packages::Inventory::Interpreters qw();

=head1 NAME

System::InvAndConf::Packages::Names - one package name for every OS, and language modules by language

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The languages whose modules can be named as LANGUAGE:MODULE.
our %LANGUAGES = (
	perl   => 1,
	python => 1,
	php    => 1,
);

=head1 SYNOPSIS

    use System::InvAndConf::Packages::Names;

    my $resolved = System::InvAndConf::Packages::Names->resolve(
        state    => { 'python:requests' => 'install', 'perl:JSON::XS' => 'install', apache => 'install' },
        versions => { python => [ '3.11', '3.12' ] },
        mapping  => { apache => { freebsd => 'apache24', debian => 'apache2', rhel => 'httpd' } },
    );
    # {
    #     state  => { 'py311-requests' => 'install', 'py312-requests' => 'install', 'p5-JSON-XS' => 'install',
    #                 'apache24' => 'install' },
    #     names  => { 'python:requests' => [ 'py311-requests', 'py312-requests' ],
    #                 'perl:JSON::XS' => ['p5-JSON-XS'], 'apache' => ['apache24'] },
    #     errors => [],
    # }

    my $parsed = System::InvAndConf::Packages::Names->parse( 'py311-requests', os => 'freebsd' );
    # { language => 'python', language_version => '3.11', module => 'requests' }

=head1 DESCRIPTION

Turns names that mean the same thing on every OS into the names the
target's package manager knows. There are two kinds.

=head2 Language Modules

C<LANGUAGE:MODULE>, optionally with C<@VERSION>, for a module of perl,
python, or php, such as C<perl:JSON::XS>, C<python:requests@3.12>, or
C<php:intl>. Each family names them its own way, and for python and php,
some put the language's version in the name.

- perl :: The module name, with C<::> or C<->, so C<perl:JSON::XS> and
C<perl:JSON-XS> are the same. Not versioned in any family. A module that
is core in the target's perl is left out, as there is nothing to
install, except on RHEL, which splits core modules into packages of
their own.

- python :: The distribution name, as pip knows it, compared ignoring
case and C<-_.>.

- php :: The extension name, as C<php -m> lists it.

The version for python and php is, in order, the C<@VERSION> of the
name, the C<versions> given, which may be a list to get the module for
each, or what C<python3>, C<python>, or C<php> points to on the target,
as from L<System::InvAndConf::Packages::Inventory::Interpreters>. Without
any of those it can not be resolved.

    family    perl              python                                php
    FreeBSD   p5-JSON-XS        py311-requests                        php83-intl
    Debian    libjson-xs-perl   python3-requests                      php8.3-intl
    RHEL      perl-JSON-XS      python3-requests, python3.11-requests php-intl
    SUSE      perl-JSON-XS      python311-requests                    php8-intl
    Arch      perl-json-xs      python-requests                       php-intl
    Alpine    perl-json-xs      py3-requests                          php83-intl
    Gentoo    dev-perl/JSON-XS  dev-python/requests                   refused

Where the name has no version in it, only the version the family
packages can be had, so asking for another is an error. That is python on
Debian, Fedora, Arch, and Alpine, and php on RHEL and Arch. RHEL's
python modules are C<python3-> for the platform python of the release,
3.6 on 8, 3.9 on 9, and 3.12 on 10, and C<python38->, C<python39->, or
C<python3.11-> and up for the others. RHEL's php version is picked by
its module stream, so C<php-> names are only checked against the php
installed. SUSE only puts php's major version in the name. Gentoo builds
python modules for every python in C<PYTHON_TARGETS>, and php extensions
are USE flags, so those are refused.

Names that do not fit the rule go in the mapping. On FreeBSD a PECL
extension, C<php83-pecl-redis>, is C<php:pecl-redis> or a mapping.

=head2 Mapping

Any name, generic or a language module, can be given in C<mapping>, a
hash of names to hashes of OS or distro names to the package name there,
C<~> meaning it is not packaged there and is left out. The keys are
os-release C<ID>s, optionally with the major C<VERSION_ID>, and
C<freebsd>, optionally with the major release, such as C<freebsd/14>.
The most specific is used, then each of C<ID_LIKE>, so C<rocky/9>,
C<rocky>, C<rhel>, C<centos>, and C<fedora> are tried for Rocky 9.

    mapping => {
        apache  => { freebsd => 'apache24', debian => 'apache2', rhel => 'httpd', opensuse => 'apache2' },
        telnetd => { freebsd => '~', debian => 'telnetd', rhel => 'telnet-server', 'rhel/10' => '~' },
    }

A mapping wins over the language rules. A name in neither is passed
through as is.

=head2 Backends

The rules for each family are in its backend,
L<System::InvAndConf::Packages::Names::backends::FreeBSD>,
L<System::InvAndConf::Packages::Names::backends::Linux::Debian>,
L<System::InvAndConf::Packages::Names::backends::Linux::RHEL>,
L<System::InvAndConf::Packages::Names::backends::Linux::SUSE>,
L<System::InvAndConf::Packages::Names::backends::Linux::Arch>,
L<System::InvAndConf::Packages::Names::backends::Linux::Alpine>, and
L<System::InvAndConf::Packages::Names::backends::Linux::Gentoo>, with
L<System::InvAndConf::Packages::Names::backends::Linux> for other
families, which knows no rules.

=head1 METHODS

=head2 resolve

Resolves a state hash, of package names to how each is wanted, such as
C<{ 'python:requests' =E<gt> 'install' }>, into one using the target's own
names. L<System::InvAndConf::Packages::Config/plan> uses it for the
packages given, the state of each being the action.

- state :: Hash ref of names to states. The states are passed along as
they are.

- versions :: Hash ref of C<python> and C<php> to a version, such as
C<3.12>, or an array ref of them.

- mapping :: See L</Mapping>.

- target, os, family :: See L<System::InvAndConf::Packages::Type/backend>.

- installed :: Array ref of the installed packages, as from
L<System::InvAndConf::Packages::Inventory::Installed>. A resolved name
that matches an installed one ignoring case takes the installed one's
spelling, as pkg and pacman match names ignoring case.

- interpreters :: Array ref as from
L<System::InvAndConf::Packages::Inventory::Interpreters>, found if not
given and needed.

- release :: The os-release hash ref of the target, found if not given.

Returns a hash ref of...

- state :: The state with the target's names. Names resolved to nothing,
as a C<~> mapping or a core module, are left out.

- names :: Hash ref of each name given to an array ref of what it
resolved to, empty for nothing, or undef if it could not be resolved. A
name that collides with another, see C<errors>, keeps an array ref of
what it resolved to without the collision.

- errors :: Array ref of what could not be resolved, as strings, such as
C<python:requests@3.12, debian only packages python 3.13>. Two names
resolving to the same one in different states is an error too.

=cut

sub resolve {
	my ( $class, %opts ) = @_;

	my $target   = System::InvAndConf::Target::normalize( $opts{target}, qw(root jail) );
	my $os       = $opts{os}    // $OSNAME;
	my $state    = $opts{state} // {};
	my %resolved = ( state => {}, names => {}, errors => [] );

	my $backend = eval { $class->backend( %opts, target => $target ) };
	my $release = $opts{release} // System::InvAndConf::Packages::Target::os_release($target) // {};
	my @keys    = mapping_keys( $release, $os );
	my $family  = 'freebsd';
	if ( $os ne 'freebsd' ) {
		$family = $opts{family} // System::InvAndConf::Packages::Target::family( $target, $os );
	}

	my %installed_as;
	foreach my $package ( @{ $opts{installed} // [] } ) {
		next if !defined( $package->{name} );
		$installed_as{ lc( $package->{name} ) } = $package->{name};
	}

	# Found once and only if a name needs them.
	my $interpreters = $opts{interpreters};
	my $defaults;
	my $find_defaults = sub {
		if ( !defined($defaults) ) {
			if ( !defined($interpreters) ) {
				$interpreters = System::InvAndConf::Packages::Inventory::Interpreters->collect(
					target => $target,
					os     => $os
				) // [];
			}
			$defaults = default_versions($interpreters);
		}
		return $defaults;
	}; ## end $find_defaults = sub

	# Native names to the generic name and state that gave them, for
	# finding two that collide.
	my %given_by;
	foreach my $name ( sort( keys( %{$state} ) ) ) {
		my $wanted = $state->{$name};
		my @natives;
		my $error;
		my $mapped = _mapped( $opts{mapping}, $name, \@keys );
		my $split  = split_name($name);
		if ( defined($mapped) ) {
			@natives = @{$mapped};
		} elsif ( defined($split) ) {
			if ( defined( $split->{error} ) ) {
				$error = $split->{error};
			} elsif ( !defined($backend) || !$backend->can('module_name') ) {
				$error = 'no naming rules for ' . ( $family // $os );
			} else {
				my @found = eval {
					_module_names(
						backend  => $backend,
						split    => $split,
						versions => $opts{versions},
						defaults => $find_defaults,
						release  => $release,
						family   => $family,
					);
				};
				if ( $EVAL_ERROR ne '' ) {
					$error = $EVAL_ERROR;
					$error =~ s/\n+\z//;
				}
				@natives = @found;
			} ## end else [ if ( defined( $split->{error} ) ) ]
		} else {
			@natives = ($name);
		}
		if ( !defined($error) ) {
			foreach my $native (@natives) {
				next if valid_native( $native, $family );
				$error = 'resolves to "' . $native . '", which is not a valid package name';
			}
		}
		if ( defined($error) ) {
			push( @{ $resolved{errors} }, $name . ', ' . $error );
			$resolved{names}{$name} = undef;
			next;
		}
		my @given;
		foreach my $native (@natives) {
			my $as = $installed_as{ lc($native) } // $native;
			my $by = $given_by{$as};
			if ( defined($by) && $by->{wanted} ne $wanted ) {
				push(
					@{ $resolved{errors} },
					$name
						. ', resolves to '
						. $as . ' as '
						. $by->{name}
						. ' does, wanted '
						. $wanted . ' not '
						. $by->{wanted}
				);
				next;
			} ## end if ( defined($by) && $by->{wanted} ne $wanted)
			$given_by{$as} = { name => $name, wanted => $wanted };
			$resolved{state}{$as} = $wanted;
			push( @given, $as );
		} ## end foreach my $native (@natives)
		$resolved{names}{$name} = \@given;
	} ## end foreach my $name ( sort( keys( %{$state} ) ) )

	return \%resolved;
} ## end sub resolve

=head2 parse

Says which language module a package of the target's family is, or
undef if it is not one. Takes a name and the options of
L<System::InvAndConf::Packages::Type/backend>. Returns a hash ref of
C<language>, C<language_version>, undef where the name has none in it,
and C<module>, normalized as by L</module_key>.

    System::InvAndConf::Packages::Names->parse( 'libjson-xs-perl', os => 'linux', family => 'debian' );
    # { language => 'perl', language_version => undef, module => 'json::xs' }

=cut

sub parse {
	my ( $class, $name, %opts ) = @_;

	return undef if !defined($name);
	my $backend = eval { $class->backend(%opts) };
	return undef if !defined($backend) || !$backend->can('parse');

	my $parsed = $backend->parse($name);
	return undef if !defined($parsed);
	$parsed->{module} = module_key( $parsed->{language}, $parsed->{module} );

	return $parsed;
} ## end sub parse

=head2 annotate

Adds C<language>, C<language_version>, and C<module> to each package of
an array ref, as from L<System::InvAndConf::Packages::Inventory::Installed>,
that is a language module, as from L</parse>. Others are left as they
are. Takes the packages and the options of L</parse>. Returns nothing.

    System::InvAndConf::Packages::Names->annotate( $packages, target => { jail => 'www' }, os => 'freebsd' );

=cut

sub annotate {
	my ( $class, $packages, %opts ) = @_;

	return if ref($packages) ne 'ARRAY';
	my $backend = eval { $class->backend(%opts) };
	return if !defined($backend) || !$backend->can('parse');

	foreach my $package ( @{$packages} ) {
		next if ref($package) ne 'HASH' || !defined( $package->{name} );
		my $parsed = $backend->parse( $package->{name} );
		next if !defined($parsed);
		$package->{language}         = $parsed->{language};
		$package->{language_version} = $parsed->{language_version};
		$package->{module}           = module_key( $parsed->{language}, $parsed->{module} );
	}

	return;
} ## end sub annotate

=head1 FUNCTIONS

=head2 split_name

Splits a C<LANGUAGE:MODULE[@VERSION]> name. Returns undef if the name is
not one, else a hash ref of C<language>, C<module>, as given but with
C<::> for perl's C<->, C<version>, undef if not given, and C<error>, if
the module or version is not valid, such as a version for perl.

    split_name('python:requests@3.12');    # { language => 'python', module => 'requests', version => '3.12' }
    split_name('libssl3:amd64');           # undef

=cut

sub split_name {
	my ($name) = @_;

	return undef if !defined($name) || ref($name);
	return undef if $name !~ /\A([a-z]+):(.*)\z/;
	my ( $language, $rest ) = ( $1, $2 );
	return undef if !$LANGUAGES{$language};

	my %split = ( language => $language, module => $rest, version => undef );
	if ( $rest =~ /\A(.*)\@([^\@]*)\z/ ) {
		$split{module}  = $1;
		$split{version} = $2;
	}
	if ( defined( $split{version} ) ) {
		if ( $language eq 'perl' ) {
			$split{error} = 'perl modules are not versioned by perl';
		} elsif ( $split{version} !~ /\A[0-9]+(?:\.[0-9]+)?\z/ ) {
			$split{error} = 'version "' . $split{version} . '" is not like 3.12';
		}
	}
	my $module = $split{module};
	if ( $language eq 'perl' ) {
		if ( $module !~ /\A[A-Za-z_][A-Za-z0-9_]*(?:(?:::|-)[A-Za-z0-9_]+)*\z/ ) {
			$split{error} //= 'not a perl module name';
		}
		$module =~ s/-/::/g;
		$split{module} = $module;
	} elsif ( $language eq 'python' ) {
		if ( $module !~ /\A[A-Za-z0-9](?:[A-Za-z0-9._-]*[A-Za-z0-9])?\z/ ) {
			$split{error} //= 'not a python distribution name';
		}
	} elsif ( $module !~ /\A[A-Za-z0-9_]+(?:-[A-Za-z0-9_]+)*\z/ ) {
		$split{error} //= 'not a php extension name';
	}

	return \%split;
} ## end sub split_name

=head2 module_key

Normalizes a module name of a language so two spellings compare equal,
lower cased, perl with C<::>, and python with runs of C<-_.> as C<->.

    module_key( 'perl',   'JSON-XS' );      # 'json::xs'
    module_key( 'python', 'Zope.Interface' );    # 'zope-interface'

=cut

sub module_key {
	my ( $language, $module ) = @_;

	return undef if !defined($module);
	my $key = lc($module);
	if ( ( $language // '' ) eq 'perl' ) {
		$key =~ s/-/::/g;
	} elsif ( ( $language // '' ) eq 'python' ) {
		$key =~ s/[-_.]+/-/g;
	}

	return $key;
} ## end sub module_key

=head2 perl_dist

Gives the distribution form of a perl module name, C<::> as C<->, as
packages are named.

    perl_dist('JSON::XS');    # 'JSON-XS'

=cut

sub perl_dist {
	my ($module) = @_;

	my $dist = $module;
	$dist =~ s/::/-/g;

	return $dist;
}

=head2 python_dist

Gives a python distribution name the way most families name its
package, lower cased with runs of C<-_.> as C<->.

    python_dist('Zope.Interface');    # 'zope-interface'

=cut

sub python_dist {
	my ($module) = @_;

	return module_key( 'python', $module );
}

=head2 version_digits

Gives a version without its dot, as C<py311-> and C<php83-> names have
it. Dies if it is not C<X.Y>.

    version_digits('3.11');    # '311'

=cut

sub version_digits {
	my ($version) = @_;

	die( 'version "' . ( $version // '' ) . '" is not like 3.12' . "\n" )
		if !defined($version) || $version !~ /\A([0-9]+)\.([0-9]+)\z/;

	return $1 . $2;
}

=head2 same_version

Dies saying so unless a wanted version is the one a family packages,
for families whose names have no version in them. A default of undef,
for an interpreter that is not installed, takes any.

- language :: C<python> or C<php>.

- version :: The version wanted.

- default :: The version the target has, from L</default_versions>.

- distro :: What to call the family in the error, such as C<debian>.

    same_version( 'python', '3.12', '3.13', 'debian' );    # dies "debian only packages python 3.13"

=cut

sub same_version {
	my ( $language, $version, $default, $distro ) = @_;

	return 1 if !defined($default);
	return 1 if $version eq $default;
	die( $distro . ' only packages ' . $language . ' ' . $default . "\n" );
}

=head2 default_versions

Picks the version of each language a target has, from its
interpreters, as from
L<System::InvAndConf::Packages::Inventory::Interpreters>. For python,
C<python3> wins over C<python>. Returns a hash ref of languages to
C<X.Y> versions, and C<perl_full>, perl's full version, such as
C<5.40.1>, for the core modules.

    default_versions( [ { name => 'python3', language => 'python', language_version => '3.11' } ] );
    # { python => '3.11' }

=cut

sub default_versions {
	my ($interpreters) = @_;

	my %defaults;
	my %rank_of = ( python3 => 0, python => 1 );
	my %rank;
	foreach my $interpreter ( @{ $interpreters // [] } ) {
		my $language = $interpreter->{language};
		next if !defined($language) || !defined( $interpreter->{language_version} );
		my $rank = $rank_of{ $interpreter->{name} // '' } // 0;
		next if defined( $rank{$language} ) && $rank{$language} <= $rank;
		$rank{$language}     = $rank;
		$defaults{$language} = $interpreter->{language_version};
		if ( $language eq 'perl' ) {
			$defaults{perl_full} = $interpreter->{version};
		}
	} ## end foreach my $interpreter ( @{ $interpreters // [...]})

	return \%defaults;
} ## end sub default_versions

=head2 mapping_keys

Gives the keys a mapping is looked up by, most specific first, from an
os-release hash ref and C<$OSNAME>. See L</Mapping>.

    mapping_keys( { ID => 'rocky', VERSION_ID => '9.4', ID_LIKE => 'rhel centos fedora' }, 'linux' );
    # ( 'rocky/9', 'rocky', 'rhel', 'centos', 'fedora' )

=cut

sub mapping_keys {
	my ( $release, $os ) = @_;

	$release //= {};
	$os      //= $OSNAME;
	my $id    = lc( $release->{ID} // '' );
	my $major = '';
	if ( ( $release->{VERSION_ID} // '' ) =~ /\A([0-9]+)/ ) {
		$major = $1;
	}
	if ( $os eq 'freebsd' ) {
		$id = 'freebsd';
		if ( $major eq '' && ( POSIX::uname() )[2] =~ /\A([0-9]+)/ ) {
			$major = $1;
		}
	}

	my @keys;
	if ( $id ne '' ) {
		push( @keys, $id . '/' . $major ) if $major ne '';
		push( @keys, $id );
	}
	foreach my $like ( split( /\s+/, lc( $release->{ID_LIKE} // '' ) ) ) {
		next if $like eq '' || grep { $_ eq $like } @keys;
		push( @keys, $like );
	}

	return @keys;
} ## end sub mapping_keys

=head2 valid_native

Returns 1 if a resolved name is safe to hand to the family's package
manager, as from L<System::InvAndConf::Packages::Config/valid_package_name>,
and not itself a C<LANGUAGE:MODULE> name, else 0.

    valid_native( 'p5-JSON-XS', 'freebsd' );    # 1

=cut

sub valid_native {
	my ( $name, $family ) = @_;

	return 0 if defined( split_name($name) );
	require System::InvAndConf::Packages::Config;

	return System::InvAndConf::Packages::Config::valid_package_name( $name, $family );
}

=head2 is_core

Returns 1 if a perl module is core in a perl version, as from
L<Module::CoreList>, else 0. A perl newer than Module::CoreList knows is
taken as the newest it does.

    is_core( 'Data::Dumper', '5.40.1' );    # 1

=cut

sub is_core {
	my ( $module, $perl_version ) = @_;

	return 0 if !defined($perl_version) || $perl_version !~ /\A([0-9]+)\.([0-9]+)(?:\.([0-9]+))?\z/;
	my $numeric = sprintf( '%d.%03d%03d', $1, $2, $3 // 0 );
	return 0 if !eval { require Module::CoreList; 1 };

	# The newest release it knows not newer than the one asked about.
	my $known;
	foreach my $release ( keys(%Module::CoreList::version) ) {
		next              if $release !~ /\A[0-9.]+\z/ || $release > $numeric;
		$known = $release if !defined($known)          || $release > $known;
	}
	return 0 if !defined($known);
	return 1 if exists( $Module::CoreList::version{$known}{$module} );

	return 0;
} ## end sub is_core

# _mapped
#
# Looks a name up in a mapping, for resolve.
#
# Args...
#   - mapping :: The mapping hash ref, may be undef.
#   - name :: The name as given.
#   - keys :: Array ref of the keys to try, from mapping_keys.
#
# Returns an array ref of what it maps to, empty for ~, or undef if the
# mapping does not have it for any of the keys.
#
# Example...
#   _mapped( { apache => { debian => 'apache2' } }, 'apache', [ 'ubuntu/24', 'ubuntu', 'debian' ] );    # [ 'apache2' ]
sub _mapped {
	my ( $mapping, $name, $keys ) = @_;

	return undef if ref($mapping) ne 'HASH' || ref( $mapping->{$name} ) ne 'HASH';
	my $by_key = $mapping->{$name};
	foreach my $key ( @{$keys} ) {
		next if !exists( $by_key->{$key} );
		my $native = $by_key->{$key};
		return [] if !defined($native) || $native eq '~' || $native eq '';
		return [$native];
	}

	return undef;
} ## end sub _mapped

# _module_names
#
# Resolves one LANGUAGE:MODULE name, for resolve.
#
# Args...
#   - backend :: The Names backend class.
#   - split :: The hash ref from split_name.
#   - versions :: The versions option of resolve, may be undef.
#   - defaults :: Code ref returning the hash ref of default_versions.
#   - release :: The os-release hash ref.
#   - family :: The family, undef where there is none.
#
# Returns the list of names it resolves to, empty for a core perl
# module. Dies saying why it can not be resolved.
#
# Example...
#   my @names = _module_names( backend => $backend, split => split_name('python:requests'), versions => { python => '3.11' },
#       defaults => sub { {} }, release => {}, family => 'freebsd' );
#   # ( 'py311-requests' )
sub _module_names {
	my (%opts) = @_;

	my $split    = $opts{split};
	my $language = $split->{language};
	my $backend  = $opts{backend};
	my $defaults = $opts{defaults}->();

	if ( $language eq 'perl' ) {
		if ( $backend->core_is_packaged ) {
			return $backend->module_name( 'perl', $split->{module}, undef, undef, $opts{release} );
		}
		return () if is_core( $split->{module}, $defaults->{perl_full} );
		return $backend->module_name( 'perl', $split->{module}, undef, undef, $opts{release} );
	}

	my @versions;
	if ( defined( $split->{version} ) ) {
		@versions = ( $split->{version} );
	} elsif ( ref( $opts{versions} ) eq 'HASH' && defined( $opts{versions}{$language} ) ) {
		my $given = $opts{versions}{$language};
		if ( ref($given) eq 'ARRAY' ) {
			@versions = @{$given};
		} else {
			@versions = ($given);
		}
	} elsif ( defined( $defaults->{$language} ) ) {
		@versions = ( $defaults->{$language} );
	}
	die(      'no version of '
			. $language
			. ' to resolve it for, set versions.'
			. $language
			. ' or install '
			. $language
			. "\n" )
		if !defined( $versions[0] );

	my @names;
	foreach my $version (@versions) {
		die( 'version "' . ( $version // '' ) . '" is not like 3.12' . "\n" )
			if !defined($version) || $version !~ /\A[0-9]+(?:\.[0-9]+)?\z/;
		my $name
			= $backend->module_name( $language, $split->{module}, $version, $defaults->{$language}, $opts{release} );
		push( @names, $name ) if !grep { $_ eq $name } @names;
	}

	return @names;
} ## end sub _module_names

1;
