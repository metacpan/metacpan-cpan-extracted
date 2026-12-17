package System::InvAndConf::Packages::Inventory::LanguageModules;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use System::InvAndConf::Area                              qw();
use System::InvAndConf::Util                              qw();
use System::InvAndConf::Target                            qw();
use System::InvAndConf::Packages::Names                   qw();
use System::InvAndConf::Packages::Inventory::Interpreters qw();
use System::InvAndConf::Packages::Inventory::Owners       qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::LanguageModules - perl, python, and php modules not installed by a package

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Lists the distributions with a .packlist, those cpan and cpanm put in,
# as name, version, and a file of each, tab separated.
our $PERL_CODE = <<'PERL';
use ExtUtils::Installed;
my $installed = ExtUtils::Installed->new( skip_cwd => 1 );
foreach my $module ( $installed->modules ) {
	next if $module eq 'Perl';
	my ($file) = grep { /\.pm\z/ } $installed->files( $module, 'all' );
	my $version = $installed->version($module);
	print join( "\t", $module, ( defined($version) ? $version : '' ), ( defined($file) ? $file : '' ) ), "\n";
}
PERL

# Lists every distribution python can import, as JSON of name, version,
# and the metadata file of each. The cwd, which -c puts first in sys.path,
# is dropped before any import, so a json.py there is not run. sys is
# built in, so can not be one. Not -I, as that hides the user site too.
our $PYTHON_CODE = <<'PYTHON';
import sys
if sys.path and sys.path[0] in ('', '.'):
    del sys.path[0]
import json, os
try:
    from importlib import metadata
except ImportError:
    sys.exit(3)
found = []
for dist in metadata.distributions():
    path = getattr(dist, '_path', None)
    file = None
    if path is not None:
        for leaf in ('METADATA', 'PKG-INFO'):
            if os.path.isfile(os.path.join(str(path), leaf)):
                file = os.path.join(str(path), leaf)
                break
        if file is None and os.path.isfile(str(path)):
            file = str(path)
    found.append([dist.metadata.get('Name'), dist.version, file])
print(json.dumps(found))
PYTHON

# Prints php's extension dir.
our $PHP_CODE = 'echo ini_get("extension_dir"), "\n";';

=head1 SYNOPSIS

    use System::InvAndConf::Packages::Inventory::LanguageModules;

    my $modules = System::InvAndConf::Packages::Inventory::LanguageModules->collect;
    # [ { language => 'perl', language_version => '5.40', module => 'App::cpanminus', version => '1.7047',
    #     source => 'manual', path => '/usr/local/lib/perl5/site_perl/App/cpanminus.pm' }, ... ]

=head1 DESCRIPTION

Lists the modules each perl, python, and php of a target has that its
package manager did not install, as from
L<System::InvAndConf::Packages::Inventory::Interpreters>, so with the
packages, as from L<System::InvAndConf::Packages::Inventory::Installed>,
what is there can be told however it got there.

- perl :: The distributions cpan, cpanm, or a C<make install> put in,
those with a C<.packlist>, via L<ExtUtils::Installed>. Packages do not
ship those. Core modules are not listed, as L<Module::CoreList> knows
them.

- python :: Every distribution C<importlib.metadata> finds, python 3.8
and up, less those whose metadata a package owns, so those pip put in.

- php :: The extensions C<php -m> lists. Those C<php -n -m> lists too
are compiled in, so C<core>. The rest are loaded from the extension dir,
and are left out if a package owns them.

Whether a package owns a file is asked of the package database, as from
L<System::InvAndConf::Packages::Inventory::Owners>. Where that can not
be told, such as on Gentoo, C<source> is C<unknown> instead of
C<manual>.

The host and FreeBSD jails, via C<jexec>, are done. A C<root> is not, as
the interpreters would have to be run.

=head1 METHODS

=head2 collect

Returns an array ref of hash refs of...

- language :: C<perl>, C<python>, or C<php>.

- language_version :: The interpreter's C<X.Y>, such as C<3.11>.

- module :: The distribution or extension, as it names itself, lower
cased for php.

- version :: Its version, or undef.

- source :: C<manual>, C<core>, or C<unknown>.

- path :: The file it was told by, or undef.

Each interpreter is done once, so C<python3> and C<python> pointing at
the same file are one. Takes C<target>, C<os>, and C<interpreters>,
taken from C<packages.interpreters> of C<collected>, the report so far,
or found, if not given. Returns undef for a root, or a jail off FreeBSD.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = System::InvAndConf::Target::normalize( $opts{target}, qw(root jail) );
	my $os     = $opts{os} // $OSNAME;
	return undef if defined( $target->{root} ) && !defined( $target->{jail} );
	return undef if defined( $target->{jail} ) && $os ne 'freebsd';
	my $interpreters = $opts{interpreters}
		// System::InvAndConf::Area::found( $opts{collected}, 'packages.interpreters' );
	$interpreters //= System::InvAndConf::Packages::Inventory::Interpreters->collect( target => $target, os => $os );
	return undef if !defined($interpreters);

	my @found;
	my %done;
	foreach my $interpreter ( @{$interpreters} ) {
		my $file = $interpreter->{target} // $interpreter->{path};
		next if !defined($file) || $done{$file};
		$done{$file} = 1;
		my $language = $interpreter->{language} // '';
		my @modules;
		if ( $language eq 'perl' ) {
			@modules = _perl_modules( $target, $file );
		} elsif ( $language eq 'python' ) {
			@modules = _python_modules( $target, $file );
		} elsif ( $language eq 'php' ) {
			@modules = _php_modules( $target, $file );
		}
		foreach my $module (@modules) {
			$module->{language}         = $language;
			$module->{language_version} = $interpreter->{language_version};
			push( @found, $module );
		}
	} ## end foreach my $interpreter ( @{$interpreters} )

	# Those a package owns are left out, the rest are manual, or unknown
	# where owners can not be told.
	my @paths = map { $_->{path} } grep { defined( $_->{path} ) && !defined( $_->{source} ) } @found;
	my $owners;
	if (@paths) {
		$owners = eval {
			System::InvAndConf::Packages::Inventory::Owners->collect(
				paths  => \@paths,
				target => $target,
				os     => $os
			);
		};
	}
	my @modules;
	foreach my $module (@found) {
		if ( !defined( $module->{source} ) ) {
			if ( !defined($owners) || !defined( $module->{path} ) ) {
				$module->{source} = 'unknown';
			} elsif ( defined( $module->{path} ) && defined( $owners->{ $module->{path} } ) ) {
				next;
			} else {
				$module->{source} = 'manual';
			}
		}
		push( @modules, $module );
	} ## end foreach my $module (@found)

	return \@modules;
} ## end sub collect

=head1 FUNCTIONS

=head2 parse_perl

Parses the output of C<$PERL_CODE>. Returns a list of hash refs of
C<module>, C<version>, and C<path>, either undef if not given.

    parse_perl("App::cpanminus\t1.7047\t/usr/local/lib/perl5/site_perl/App/cpanminus.pm\n");
    # ( { module => 'App::cpanminus', version => '1.7047', path => '/usr/local/lib/perl5/site_perl/App/cpanminus.pm' } )

=cut

sub parse_perl {
	my ($output) = @_;

	my @modules;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		my ( $module, $version, $path ) = split( /\t/, $line, -1 );
		next if !defined($module) || $module eq '';
		push(
			@modules,
			{
				module  => $module,
				version => _or_undef($version),
				path    => _or_undef($path),
			}
		);
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return @modules;
} ## end sub parse_perl

=head2 parse_python

Parses the output of C<$PYTHON_CODE>, as for L</parse_perl>. Each
distribution is listed once, the first found, as python would import.

    parse_python('[["requests", "2.32.3", "/usr/lib/python3/dist-packages/requests-2.32.3.dist-info/METADATA"]]');
    # ( { module => 'requests', version => '2.32.3',
    #     path => '/usr/lib/python3/dist-packages/requests-2.32.3.dist-info/METADATA' } )

=cut

sub parse_python {
	my ($output) = @_;

	return () if !defined($output);
	my $found = eval { JSON->new->decode($output) };
	return () if ref($found) ne 'ARRAY';

	my @modules;
	my %seen;
	foreach my $entry ( @{$found} ) {
		next if ref($entry) ne 'ARRAY' || !defined( $entry->[0] ) || ref( $entry->[0] );
		my $key = System::InvAndConf::Packages::Names::module_key( 'python', $entry->[0] );
		next if $seen{$key};
		$seen{$key} = 1;
		push(
			@modules,
			{
				module  => $entry->[0],
				version => _or_undef( $entry->[1] ),
				path    => _or_undef( $entry->[2] ),
			}
		);
	} ## end foreach my $entry ( @{$found} )

	return @modules;
} ## end sub parse_python

=head2 parse_php_modules

Parses C<php -m>, giving a list of the extension names lower cased, both
the PHP and Zend ones.

    parse_php_modules("[PHP Modules]\nCore\nintl\n\n[Zend Modules]\nZend OPcache\n");    # ( 'core', 'intl', 'zend opcache' )

=cut

sub parse_php_modules {
	my ($output) = @_;

	my @names;
	my %seen;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		$line                        =~ s/\A\s+//;
		$line                        =~ s/\s+\z//;
		next if $line eq '' || $line =~ /\A\[.*\]\z/;
		my $name = lc($line);
		next if $seen{$name};
		$seen{$name} = 1;
		push( @names, $name );
	}

	return @names;
} ## end sub parse_php_modules

# _or_undef
#
# Gives undef for an empty or missing value, for the parsers.
#
# Args...
#   - value :: The value.
#
# Returns the value, or undef if it was '' or undef.
#
# Example...
#   _or_undef('');    # undef
sub _or_undef {
	my ($value) = @_;

	return undef if !defined($value) || ref($value) || $value eq '';

	return $value;
}

# _run
#
# Runs a command on the target, via jexec for a jail.
#
# Args...
#   - target :: The normalized target.
#   - command :: The command and its args.
#
# Returns its output, or undef if it failed.
#
# Example...
#   _run( { jail => 'www' }, '/usr/local/bin/php', '-m' );
sub _run {
	my ( $target, @command ) = @_;

	if ( defined( $target->{jail} ) ) {
		return System::InvAndConf::Util::run_command( 'jexec', $target->{jail}, @command );
	}

	return System::InvAndConf::Util::run_command(@command);
}

# _perl_modules
#
# Lists a perl's distributions installed with a .packlist, for collect.
#
# Args...
#   - target :: The normalized target.
#   - perl :: The perl to run.
#
# Returns the list from parse_perl, without source.
#
# Example...
#   my @modules = _perl_modules( {}, '/usr/bin/perl' );
sub _perl_modules {
	my ( $target, $perl ) = @_;

	return parse_perl( _run( $target, $perl, '-e', $PERL_CODE ) );
}

# _python_modules
#
# Lists a python's distributions, for collect.
#
# Args...
#   - target :: The normalized target.
#   - python :: The python to run.
#
# Returns the list from parse_python, without source.
#
# Example...
#   my @modules = _python_modules( {}, '/usr/bin/python3.13' );
sub _python_modules {
	my ( $target, $python ) = @_;

	return parse_python( _run( $target, $python, '-c', $PYTHON_CODE ) );
}

# _php_modules
#
# Lists a php's extensions, for collect. Those compiled in are core, the
# rest are given by their file in the extension dir.
#
# Args...
#   - target :: The normalized target.
#   - php :: The php to run.
#
# Returns a list of hash refs of module, version, always undef, path,
# the extension's file, and source, core for those compiled in.
#
# Example...
#   my @modules = _php_modules( {}, '/usr/bin/php8.3' );
#   # ( { module => 'core', source => 'core', ... }, { module => 'redis', path => '/usr/lib/php/20230831/redis.so', ... } )
sub _php_modules {
	my ( $target, $php ) = @_;

	my $loaded = _run( $target, $php, '-m' );
	return () if !defined($loaded);
	my %core = map { $_ => 1 } parse_php_modules( _run( $target, $php, '-n', '-m' ) );
	my $dir  = _run( $target, $php, '-r', $PHP_CODE );
	if ( defined($dir) ) {
		($dir) = split( /\n/, $dir );
	}

	my @modules;
	foreach my $name ( parse_php_modules($loaded) ) {
		my %module = ( module => $name, version => undef, path => undef );
		if ( $core{$name} ) {
			$module{source} = 'core';
		} elsif ( defined($dir) && $dir =~ m{\A/} ) {
			my $file = $name;
			$file =~ s/\Azend //;
			$file =~ s/ /_/g;
			$module{path} = $dir . '/' . $file . '.so';
		}
		push( @modules, \%module );
	} ## end foreach my $name ( parse_php_modules($loaded) )

	return @modules;
} ## end sub _php_modules

1;
