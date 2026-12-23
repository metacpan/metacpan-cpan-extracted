package Web::VWF;

# njh@nigelhorne.com

use strict;
use warnings;
# use diagnostics;

use version; our $VERSION = version->declare('0.005.1');

BEGIN {
	# Sanitize environment variables
	delete @ENV{qw(IFS CDPATH ENV BASH_ENV)};
	# For insecurity.  Not on Windows, which finds the DLLs that XS modules need
	# through PATH, and has no such directories
	$ENV{'PATH'} = '/usr/local/bin:/bin:/usr/bin' if($^O ne 'MSWin32');
}

no lib '.';

use Log::WarnDie 0.09;
use Carp::Always;
use CGI::ACL 0.06;	# For deny_cloud
use CGI::Carp qw(fatalsToBrowser);
use CGI::Info 0.94;	# Gets all messages
use CGI::Lingua 0.61;
use CHI;
use Class::Simple;
use Config::Abstraction;
use Database::Abstraction;
# use Devel::Confess;
use Fcntl qw(:flock);
use File::Basename;
# The address is always defined: CGI::Alert warns about an undefined one, which
# fails the B::Lint/warnings::unused check in CI and, in a FastCGI worker where
# SERVER_ADMIN is not set, fills the log on every start.
#
# CGI::Alert cannot be installed on Windows: its Build.PL and Makefile.PL die with
# "OS unsupported", which made every Windows install of this distribution fail.  So
# it is a recommendation, not a prerequisite (see Makefile.PL), and is loaded here
# instead of with "use".  It has to be loaded in a BEGIN block, as "use" would, and
# not at run time: it has an INIT block, which perl runs only for code compiled
# before the run phase starts ("Too late to run INIT block" otherwise).
BEGIN {
	unless($^O eq 'MSWin32') {
		my $address = $ENV{'SERVER_ADMIN'} || 'webmaster@localhost';
		# Say so when it is missing, because errors are then not mailed to the administrator
		unless(eval { require CGI::Alert; CGI::Alert->import($address); 1 }) {
			warn "CGI::Alert is not installed: errors will not be mailed to $address\n";
		}
	}
}
use FCGI;
use FCGI::Buffer;
use HTTP::Status;
use Log::Abstraction;
use Error qw(:try);
use File::Spec;
use Object::Configure;
use Params::Get;
use POSIX qw(strftime);
use Readonly;
use Scalar::Util;
use Module::Runtime qw(require_module);	# Safe dynamic module loading; avoids string eval
use Timer::Simple;
use Time::HiRes;

# Running with -T has given "Insecure dependency in require" from
# Module::Runtime, so taint mode is not used.
use autodie qw(:all);

# Where to find the site's own page modules and configuration.  The framework
# modules themselves are installed by Web-VWF, so this only needs to point at
# the site's own lib directory when the site has page subclasses of its own.
use lib CGI::Info::script_dir() . '/../lib';

use Web::VWF::Allow;
use Web::VWF::Blacklist;
use Web::VWF::Config;
use Web::VWF::Throttle ();
use Web::VWF::Utils;

# $TAINT = 1;
# taint_env();

# Soft rate-limit: present a CAPTCHA challenge when a client exceeds this
# many requests within $TIME_WINDOW.  Overridable via the config file.
Readonly my $MAX_REQUESTS => 100;
Readonly my $TIME_WINDOW => '60s';	# CHI-style duration string

Readonly my @suffixlist => ('.pl', '.fcgi');

# Set up by _init() on the first call to run(), not when the module is loaded.
# Loading a module should do no work: reading configuration here meant that
# anything that executed the page script while it was still compiling - such as
# a configuration reader that took the script for its own configuration file -
# ran the framework again inside itself, with any errors silently swallowed.
my $info;
my $script_name;
my $tmpdir;

# $vwflog holds the path to the CSV access log; resolved from config on first request.
my $vwflog;

my $lingua_cache;
my $buffercache;

# Also set by _init()
my $script_dir;
my $env_prefix;
my $config_abstraction;
my $logger;
my %failing;	# which writes (vwf.log, syslog) have been reported as failing

# True while run() is executing, so that a nested call can be refused
our $RUNNING;

# -- What a site declares, and what it gets if it declares nothing -----------
# The directory its databases are in, the data modules it loads, the languages
# it offers and the addresses it allows or trusts are all site settings, read
# from the domain's configuration file - see "CONFIGURATION" in Web::VWF's
# documentation.  What is below is what this script used to hardcode, so a site
# that says nothing behaves exactly as it did before.  The settings are resolved
# by _site_setup() on the first request, because the configuration cannot be read
# until the domain is known.
Readonly my $DEFAULT_DATABASE_DIR => 'databases';		# beside cgi-bin/
Readonly my @DEFAULT_DATA_MODULES => qw(Web::VWF::Data::index);
Readonly my @DEFAULT_SUPPORTED_LANGUAGES => qw(en-gb);
# Only the machine itself is trusted until a site says who else is.
#
# It is not called allowed_ips because that is a CGI::ACL constructor argument,
# and CGI::ACL's new() runs the site's configuration through
# Object::Configure::configure(), which hands a key of that name straight to it
# as a string where a hash is expected, breaking the ACL outright.
Readonly my @DEFAULT_ALLOW_IPS => qw(127.0.0.1);
# Loopback and private addresses are exempt from rate limiting.
Readonly my @DEFAULT_RATE_LIMIT_TRUSTED_IPS => qw(127.0.0.1 192.168.1.1);

# The access log is the one data module this script builds itself, because which
# log to read comes from the vwflog setting; its class is loaded here so that
# doit() can construct it without a compile-time use.
require_module('Web::VWF::Data::vwf_log');
Web::VWF::Data::vwf_log->import() if(Web::VWF::Data::vwf_log->can('import'));

# Resolved from the configuration by _site_setup(): the directory holding the
# site's databases, and the data handles it declared, by the name each is passed
# to a page under (index, say).
my $database_dir;
my %data;

# The lists from the configuration, likewise.
my @supported_languages;
my @rate_limit_trusted_ips;

# $config is populated lazily inside doit() so that per-domain configuration
# is loaded after the FCGI request has been accepted and the domain is known.
my $config;

# The pages that may be loaded; worked out in doit() since it needs $config
my @valid_pages;

# What each valid page says it is for, keyed by page name; only the pages the
# site described in its configuration have an entry.  Used by the 300 response.
my %page_description;

# Where a page's module is, for the pages that have a <directory> of their own
# or inherit <display><directory>; any other page's module is found in @INC.
my %page_directory;

# FastCGI signal handling: the FCGI process lives across many requests so we
# cannot exit immediately on SIGTERM/SIGUSR1 - we set a flag and exit cleanly
# after the current request finishes.  See http://fastcgi.com/docs/faq.html#PerlSignals
my $requestcount = 0;
my $handling_request = 0;	# 1 while inside doit(), 0 between requests
my $exit_requested = 0;		# set to 1 by sig_handler; checked after each request

# In-memory set of IPs that have been permanently blacklisted this process
# lifetime (e.g. for sending SQL-injection strings).
my %blacklisted_ip;

# Per-IP request counter cache; created lazily on first request.
my $rate_limit_cache;

# The CGI::ACL object is built on the first request, once $config is loaded,
# because the country blacklist (Web::VWF::Blacklist) can come from the config file.
my $acl;

=head1 NAME

Web::VWF - Versatile Web Framework - easily build a website to support different languages and client platforms

=head1 VERSION

Version 0.005.1

=head1 SYNOPSIS

A site's page script, F<cgi-bin/page.fcgi>, is all of this:

	use FindBin;
	use Web::VWF;

	Web::VWF->new({ directory => "$FindBin::Bin/../conf" })->run();

=head1 DESCRIPTION

Web::VWF is L<VWF|https://github.com/nigelhorne/vwf>, the Versatile Web
Framework, packaged as a CPAN distribution.  It is an MVC framework for
building responsive websites that adapt to the client's language, to the kind
of client (web, mobile, robot, search engine or AI crawler) and to whichever
database back end the site uses.

This module is the distribution's front door: it holds the version number, this
overview, and the one thing a site builds by hand - L</new>, the site's
configuration and the directory the server keeps it in.  The work of the
framework is done by these modules:

=over 4

=item L<Web::VWF::Display>

The page renderer.  Given the configuration, the browser's language and the
kind of client it is, it finds the right template for a page and renders it.
A site subclasses it for each of its pages.

=item L<Web::VWF::Config>

Reads the site's XML configuration.

=item L<Web::VWF::Allow>

Access control and rate limiting.

=item L<Web::VWF::Blacklist>

The country blacklist, shared by the page script, L<Web::VWF::Allow> and
L<Web::VWF::Display>.

=item L<Web::VWF::Utils>

Cache initialisation and the Haversine distance calculation.

=item L<Web::VWF::CAPTCHA>

reCAPTCHA integration and the bypass that follows a solved challenge.

=item L<Web::VWF::Mail>

Sends mail through sendmail(1), signed with DKIM when the site has a key.

=item L<Web::VWF::Throttle>

A YAML backend for Data::Throttler that also works on Windows.

=item L<Web::VWF::Data::E<lt>sourceE<gt>>

The data access layer: CSV, XML and SQLite, through Database::Abstraction.

=back

F<example/> in this distribution is a small working site to copy and adapt:
F<example/cgi-bin/page.fcgi> is the page script, F<example/conf/default> is the
configuration (placeholders only - put real keys in your own copy), and
F<example/templates/> holds the templates.  Run it from the command line with
C<CONFIG_DIR=$(pwd)/example/conf root_dir=$(pwd)/example perl -Ilib example/cgi-bin/page.fcgi page=index>.

A site's templates sit under a path built from the page's class name,
so the file to change when the page module is C<Web::VWF::Display::index> is
F<templates/web/Web/VWF/Display/index.tmpl> - see L<Web::VWF::Display>
for the rest of the search order.

A site that used to carry a renamed copy of VWF of its own deletes that copy,
installs this distribution, renames C<VWF::> to C<Web::VWF::> in its own code,
and moves its templates from C<.../VWF/Display/> to C<.../Web/VWF/Display/>.

=head1 SETTING UP A NEW WEBSITE

First install this distribution on the web server.  The framework and its pages
(C<index>, C<meta_data> and C<captcha>) are then found in C<@INC>, so a new site
needs only a page script, a configuration file and templates.  From the
distribution's directory, with C<SITE> set to the new site's directory:

	mkdir -p $SITE/cgi-bin $SITE/conf $SITE/databases $SITE/templates/web/Web/VWF/Display
	cp example/cgi-bin/page.fcgi $SITE/cgi-bin/
	cp example/databases/index.csv $SITE/databases/
	cp example/templates/web/Web/VWF/Display/index.tmpl \
		example/templates/web/Web/VWF/Display/meta_data.tmpl \
		example/templates/web/Web/VWF/Display/captcha.tmpl \
		$SITE/templates/web/Web/VWF/Display/
	chmod +x $SITE/cgi-bin/page.fcgi

Then write F<$SITE/conf/default>.  This is enough to start with:

	<?xml version="1.0"?>
	<config>
		<root_dir>/path/to/the/site</root_dir>
		<vwflog>/var/log/example.com/vwf.log</vwflog>
		<display>
			<page>
				<name>index</name>
				<description>The home page</description>
			</page>
		</display>
		<SiteTitle>
			<Default>My Site</Default>
		</SiteTitle>
		<security>
			<csrf>
				<secret>the output of: openssl rand -hex 32</secret>
			</csrf>
		</security>
	</config>

The web server must be able to write the C<vwflog> file.  To show a CAPTCHA to
a client that makes too many requests, add L</C<recaptcha>>.  F<example/conf/default>
shows more settings, but do not use it unchanged: it names the example's own
C<states> and C<planets> pages and their data, and its keys and secrets are placeholders.

Test the site from the command line before pointing the web server at it:

	CONFIG_DIR=$SITE/conf root_dir=$SITE perl $SITE/cgi-bin/page.fcgi page=index

C<CONFIG_DIR> stops configuration found elsewhere on the machine, such as in
F<~/lib/conf>, being mixed in.

Some things to bear in mind:

=over 4

=item *

If the configuration has a C<< <display><directory> >>, page modules are loaded
from there and I<not> from C<@INC>, so copy them into it:

	cp lib/Web/VWF/Display/index.pm lib/Web/VWF/Display/meta_data.pm /that/directory/

C<captcha.pm> is always taken from the installed distribution.  A copied module
must be copied again after an upgrade.

=item *

A module and its template go together.  After copying a newer F<meta_data.pm>,
copy F<meta_data.tmpl> too, or the charts will be missing.

=item *

Templates may be under F<templates/default/web/> instead of F<templates/web/>.
Copy to whichever the site already uses.

=item *

The contact form on the home page needs F<databases/index.csv>, which lists
who it can send to.  Replace the example's entries with your own.  The rest of
the site works without it.  The form also needs C<security.csrf.secret>, as
above; delete the form from F<index.tmpl> if the site has nobody to contact.

=item *

The configuration above leaves out the C<meta_data> dashboard, because it shows
details of the server and its traffic to anyone who asks for it.  If you want it
to be public, add it inside C<< <display> >>:

	<page>
		<name>meta_data</name>
		<description>Charts of the server and its traffic</description>
	</page>

and test it with C<page=meta_data>.

=back

=head1 CONFIGURATION

A site is configured by files, usually XML, in its F<conf/> directory (see
L<Web::VWF::Config> for where they are looked for, in which order, and how an
environment variable of the same name as a top-level key overrides that key).
The file named F<default> is read first, then one named for the site's domain
name, then C<$CONFIG_FILE>.  F<example/conf/default> is a complete working
example.

Every setting is optional.  What a site does not say gets the default given
below, which is what the framework did before the setting existed.

=head2 Environment variables

=over 4

=item C<CONFIG_DIR>

The one directory configuration is read from.  When it is set nothing else is
searched.  It must exist.

=item C<CONFIG_FILE>

An extra configuration file, read after C<default> and the domain's file.

=item C<root_dir>

The site's own directory: where the templates are.  It also overrides the C<root_dir> of every cache driver,
and the one in the configuration.  The server's directory of sites, for a
server that has one directory for each, is the C<directory> argument of
L</new> and defaults to this variable and then to F</usr/lib/vwf>.

=item C<CACHEDIR>, C<CACHE_DIR>

Where the file-based caches (C<File> and C<BerkeleyDB>) are kept, so that they
need not be inside the site: C<CACHEDIR> is used if it is set and not empty,
else C<CACHE_DIR>.  Either beats C<root_dir> above, and the directory is
created if it does not exist.

=back

=head2 Pages: C<display>

	<display>
		<directory>/path/to/modules</directory>
		<page>
			<name>states</name>
			<description>Displays information about the U.S. states</description>
			<directory>/path/to/this/page</directory>
		</page>
	</display>

One C<page> for each page that C<?page=> may name.  The C<name> is required and
may only be word characters.  The C<description> is shown in the C<300 Multiple
Choices> response, which lists the pages when no C<page> is given.  A page is
the class C<Web::VWF::Display::E<lt>nameE<gt>> and its template.

C<directory> says where the page modules are.  In C<display> it is the default
for all of them, in a C<page> it is that page's alone and wins.  It is where the
F<E<lt>nameE<gt>.pm> file is, not a directory of templates.  A relative one is
taken from the directory the page script is in.  A page with no directory at
all is found in C<@INC>.

With no C<page> at all, C<display>'s C<directory> is searched and every F<.pm>
in it, except F<captcha.pm>, is a page.  With no C<display> either, that is
F<../lib/Web/VWF/Display> beside the script.

The old C<pages> is read when there is no C<display>, as is its old form of one
string of names, C<< <pages>index, meta_data</pages> >>.

=head2 Data: C<databases> and C<data>

	<databases>
		<directory>/path/to/files</directory>
	</databases>
	<data>
		<directory>/path/to/drivers</directory>
		<driver>
			<name>states</name>
			<description>List of data about the U.S. states</description>
			<directory>/path/to/this/driver</directory>
		</driver>
	</data>

C<databases> says where the data files are (CSV, XML, SQLite), and C<data> where the
drivers that read them are: the L<Database::Abstraction> subclasses.  They are
separate so that the files may be kept apart from code.

C<databases>'s C<directory> is the directory of the data files.  Default:
F<../databases> beside the script.  Pages are told it as C<database_dir> and
C<databasedir>.  The old top-level C<database_dir> is read when there is no
C<directory> in C<databases>.

One C<driver> in C<data> for each driver a page may use.  A page is given each as
a variable named for the last part of its class, lower-cased: the module
C<Web::VWF::Data::states> is C<$states> in the page.  A C<name> with no C<::> in it is
a C<Web::VWF::Data::> module; one with C<::>, such as C<Bands::Data::bands>, is
used as written.  The C<description> is only logged.

C<directory> is where the driver's F<.pm> file is, named for the last part of the
class: in the C<driver> for that driver alone, in C<data> for all of them.  With
neither, the drivers are looked for in the C<databases> directory.  A driver that
is not in the C<data> or C<databases> directory is taken from C<@INC>, which is
how a site uses the distribution's own C<Web::VWF::Data::index>.  Only the
C<directory> of a C<driver> is strict: a driver that is not in it is not loaded.

What is loaded, in order of preference:

=over 4

=item 1. the C<driver> elements;

=item 2. the old C<data_modules>, one string of names, C<index, states> (an empty
one means none);

=item 3. every F<.pm> in the C<data> directory, or failing that the C<databases>
directory;

=item 4. the default, C<Web::VWF::Data::index>.

=back

A module that cannot be loaded is logged and skipped; the pages that do not
need it still work.

Take care in naming a driver's own configuration: the drivers are given the
configuration's top-level keys as their constructor arguments, so a key called
C<data> would replace the rows of every database.  The framework discards those
rows, but a driver of your own that is constructed elsewhere must do the same.

=head2 Other settings

=over 4

=item C<supported_languages>

The languages the site has templates for.  Default: C<en-gb>.

=item C<allow_ips>

Addresses always allowed through the access control.  Default: C<127.0.0.1>;
a site should add its own.  It is not called C<allowed_ips>,
which would be taken as a constructor argument by L<CGI::ACL>.

=item C<rate_limit_trusted_ips>

Addresses never rate limited.  Default: C<127.0.0.1> and C<192.168.1.1>.

=item C<blacklist_countries>

Two-letter country codes to refuse.  Default: C<BY MD RU CN BR UY TR MA VE SA
CY CO MX IN RS PK UA XH>.  Setting it replaces the list.

=item C<vwflog>

The path of the access log, a CSV file that the C<meta_data> page reads.
Default: F<vwf.log> in the log directory L<CGI::Info> chooses.

=item C<root_dir>

The site's own directory, as the environment variable of the same name, which
wins.  When it is set, the output of pages other than the home page and mail
sending is also saved, for a day, in F<save_to> inside it, by L<FCGI::Buffer>.

=item C<twitter>

A Twitter handle, which gives the pages a tweet button.

=item C<SiteTitle>, C<contact>, and any other key

All of the configuration is available to the templates, so a site may put its
own settings in it.  C<SiteTitle> and C<contact> in the example are only
that.

=item C<syslog>

Either a true value or a set of options.  It is passed to L<CGI::Info>, to log
to syslog, and each access record is also sent to syslog, with the facility
C<local0> and the level C<info>.  The options C<type>, C<host>, C<port>,
C<path> and C<timeout> say how to reach the daemon, as for C<setlogsock> in
L<Sys::Syslog>; C<server> is accepted for C<host>.  C<type> defaults to C<udp>
when a C<host> is given and to C<unix> when a C<path> is.  With none of the
three, or with a plain true value, the system's usual syslog is used.

If a record cannot be sent the request is still served, and only the first
failure is logged until a record is sent again.

=item C<DKIMSelector>, C<DKIMKey>

The selector and the private key file with which the mail the contact page
sends is signed.  Without both it is sent unsigned.  See L<Web::VWF::Mail>.

=back

List-valued settings (C<supported_languages>, C<allow_ips>,
C<rate_limit_trusted_ips>, C<blacklist_countries>) may be written as one string
separated by commas or spaces, or as an element with one child for each value.

=head2 C<recaptcha>

	<recaptcha>
		<enabled>1</enabled>
		<site_key>...</site_key>
		<secret_key>...</secret_key>
	</recaptcha>

Google reCAPTCHA, from L<https://www.google.com/recaptcha/admin>.  When it is
enabled a client past the soft rate limit is shown a challenge instead of
being refused.  When it is not, the hard limit refuses with a plain-text C<429>.

=head2 C<security>

=over 4

=item C<security.rate_limiting.max_requests>

Requests from one address in the C<time_window> after which the CAPTCHA is
shown.  Default: 100.

=item C<security.rate_limiting.max_requests_hard>

After which the request is refused.  Default: one and a half times
C<max_requests>.  Requests answered with the CAPTCHA count towards it.

=item C<security.rate_limiting.time_window>

A duration such as C<60s> or C<5 minutes>.  Default: C<60s>.  Requests are
counted in a window of this length, which starts with the first of them.

=item C<security.rate_limiting.captcha_bypass_duration>

How long a solved CAPTCHA exempts the client from the limit.  Default: C<300s>.

=item C<security.ids_threshold>

The L<CGI::IDS> impact above which a request is treated as an attack.
Default: 50.

=item C<security.csrf.enable>

Set to C<0> to turn off CSRF protection: pages with a form are then given no
cookie, and the contact form is not checked.  Default: 1.

=item C<security.csrf.secret>

The secret the CSRF tokens are signed with.  Without one a random secret is
made for each process, so a form made by one worker is refused by another: set
it on any site with a form, including the contact form.  Use a secret of your
own, never the example's.  See L<Web::VWF::Display>.

=item C<security.content_security_policy>

Sources to add to the C<Content-Security-Policy> header, for scripts, images and
so on that your own templates load from elsewhere.  See
L<Web::VWF::Display/Content-Security-Policy>.

=back

=head2 C<throttle>

The per-address throttle used by L<Web::VWF::Allow> and by
L<Web::VWF::Display>.  They share one file but count separately, so each allows
C<max_items>.  See L<Web::VWF::Throttle>.

=over 4

=item C<throttle.max_items>

Requests allowed in the interval.  Default: 30.

=item C<throttle.interval>

The interval, in seconds.  Default: 90.

=item C<throttle.file>

The file the counts are kept in.  Default: F<throttle> in the temporary
directory.

=back

=head2 Caches: C<disc_cache> and C<memory_cache>

	<disc_cache>
		<driver>File</driver>
		<root_dir>/var/tmp/cache</root_dir>
	</disc_cache>

The L<CHI> caches.  C<driver> is one of C<Memory>, C<BerkeleyDB>, C<DBI>,
C<Redis>, C<Memcached>, C<SharedMem>, C<File> or C<Null>.  Default for
C<disc_cache>: C<BerkeleyDB>, or C<File> where that is not installed; for
C<memory_cache>: C<Memory>.  The other keys depend on the driver:

=over 4

=item C<root_dir>

For C<File> and C<BerkeleyDB>.  Overridden by C<$CACHEDIR>, C<$CACHE_DIR> and
C<$root_dir>, in that order.  It must exist and be writable unless one of the
environment variables made it.

=item C<server> (or C<host>) and C<port>

For C<Memcached>: C<host:port> pairs separated by commas, or a host with the
port in C<port>.  Default: C<127.0.0.1:11211>.

=item C<connect>, C<create_table>

For C<DBI>: the DSN, which is required, and whether to create the table
(default: yes).

=item C<reconnect>, C<every>, C<encoding>, C<redis_options>

For C<Redis>, which also takes C<server> (or C<host>) and C<port> as above.

=item C<shm_key>, C<shm_size>, C<max_size>

For C<SharedMem>; C<shm_key> is required.

=item C<global>, C<datastore>

For C<Memory>; not both.

=back

=head1 SUBROUTINES/METHODS

=head2 new

The configuration of a site, and the directory the server keeps it in.

B<Parameters:>

=over 4

=item * C<directory> - The directory the server keeps the configuration of the
sites it serves in: one directory per site, named after the site, so that a site
reached as F<example.com> is configured from F</usr/lib/vwf/example.com>.  Any
other root can be named here - F</etc/vwf>, F</usr/local/etc/vwf> - and the
default is F</usr/lib/vwf>.  Optional.

=item * C<config_directory> - Another directory to look for the configuration
in, ahead of the usual ones.  It must exist.  Optional.

=item * C<config_file> - The name of another configuration file, looked for in
the configuration directories and read after the others.  Optional.

=item * C<config> - A hash of settings that replace those of the same top-level
name in the files.  An environment variable still beats them.  Optional.

=item * C<info>, C<logger> - Accepted but not used: C<run> makes its own.

=back

C<directory> and C<config_directory> can also be set at run time with
L<Object::Configure>, for example with the environment variables
C<Web__VWF__directory> and C<Web__VWF__config_directory>.  What is set that way
wins over the argument.  No other argument is affected.  C<config_directory>
must exist, and is not searched when C<CONFIG_DIR> is set.

=head3 API SPECIFICATION

=head4 INPUT

	{
		directory => { type => 'string', optional => 1 },
		info => { type => 'object', optional => 1 },
		logger => { type => 'object', optional => 1 },
		config_directory => { type => 'string', optional => 1 },
		config_file => { type => 'string', optional => 1 },
		config => { type => 'hashref', optional => 1 },
	}

C<new> croaks with C<directory must be a string> when C<directory> is a reference.

=head4 OUTPUT

	{ type => 'object', isa => 'Web::VWF' }

=cut

sub new
{
	my $proto = shift;
	my $params = Params::Get::get_params(undef, \@_) // {};

	my $class = ref($proto) || $proto;

	# directory and config_directory can also be set at run time.  Object::Configure
	# is given nothing else: to it, config_file is a file to read at once, but here
	# it is a name that Web::VWF::Config looks for later.  What it returns has extra
	# entries, such as a logger of its own, so only those two are taken from it.
	my %own = map { exists($params->{$_}) ? ($_ => $params->{$_}) : () } qw(directory config_directory);
	my $configured = Object::Configure::configure($class, \%own);
	my $directory = $configured->{'directory'};

	if(defined($directory) && ref($directory)) {
		Carp::croak('directory must be a string');
	}

	# A copy, so that the caller's hash is not changed
	if(defined($configured->{'config_directory'})) {
		$params = { %{$params}, config_directory => $configured->{'config_directory'} };
	}

	return bless {
		directory => $directory,
		params => $params,
	}, $class;
}

=head2 run

Serve requests.  It accepts FastCGI requests one after another and sends each
one to the page named by C<?page=>, as described in L</DESCRIPTION>; an error in
one request is logged and does not end the worker.

The loop ends, and C<run> returns, when the web server asks the worker to exit,
after a TERM or USR1 signal, or when the page script has been changed since the
worker started, so that the next request starts a worker with the new code.

When C<REMOTE_ADDR> is not set, which is how the script is run from a command
line, there is no web server: C<run> handles one request, built from the
command-line arguments such as C<page=index>, turns caching off, takes the
language from C<LANG> and prints debug logging to STDOUT among the response.

C<run> refuses to run again from inside itself, and to run while the script is
still being compiled, which happens when something reads the page script as if
it were a configuration file.  It prints a message on STDERR and returns.

The value of a C<csrf_token> parameter is not written to the access log or to
syslog.

If the access log (the C<vwflog> setting) does not exist or is empty, it is
created with its header row before the page is rendered.  A log that cannot be
written does not stop the request.  The first failure is reported to the logger,
and no more until a record is written again.  Text in the access log and in
syslog is written as UTF-8.

Apart from C<200> for a rendered page, and C<304> from L<FCGI::Buffer> when the
client's copy is current, the responses are:

=over 4

=item C<300> - no C<page> was given; the pages are listed

=item C<302> - a reCAPTCHA was solved; the client is sent back to the page

=item C<400> - the page said that it does not know what to display

=item C<403> - access was refused (including by the throttle in
L<Web::VWF::Allow>), or the page failed

=item C<404> - the page is unknown or could not be constructed

=item C<429> - the client is over a rate limit, or the throttle of the page

=item C<500> - a module that the page needs is not installed

=back

=head3 API SPECIFICATION

=head4 INPUT

	{}

=head4 OUTPUT

	{ type => 'undef' }

=cut

=head2 _directory

Internal: not part of the public interface.  The directory the server keeps this site's configuration in: what C<new()> was
given, or F</usr/lib/vwf>.  L<Web::VWF::Config> adds the site's own name to it.

=head3 API SPECIFICATION

=head4 INPUT

	{}

=head4 OUTPUT

	{ type => 'string' }

=cut

sub _directory
{
	my $self = shift;

	return $self->{'directory'} // $ENV{root_dir} // $Web::VWF::Config::DEFAULT_DIRECTORY;
}

=head2 sig_handler

Internal: not part of the public interface, though it is a plain function, not a
method.  The handler for TERM and USR1.  It sets the flag that makes C<run> leave its loop and, if no
request is being handled, flushes the response cache and statistics, detaches
L<Log::WarnDie> and exits at once.  Mid-request it only sets the flag, so the
response in flight is sent whole.

=head3 API SPECIFICATION

=head4 INPUT

	{ signal => { type => 'string' } }

=head4 OUTPUT

	{ type => 'undef' }

=head2 choose

Internal: a plain function.  Sends the C<300 Multiple Choices> response: plain
text that lists C<?page=> and the description of each page the site serves, with
a C<Last-Modified> header from the page script.  The list is left out for
C<HEAD>.  It does nothing when the status of the request is already not 200,
as for an unknown page, where the status line is sent elsewhere.

=head3 API SPECIFICATION

=head4 INPUT

	{}

=head4 OUTPUT

	{ type => 'undef' }

=head2 duration_seconds

Internal: a plain function.  Converts a duration such as C<60s>, C<2 minutes> or
C<90> to whole seconds, with L<Time::Duration::Parse>.  A string of digits is
already seconds.  One that cannot be parsed is logged as a warning, and
counts as 60 seconds.

=head3 API SPECIFICATION

=head4 INPUT

	{ duration => { type => 'string' } }

=head4 OUTPUT

	{ type => 'integer', min => 0 }

=head2 blacklisted

Internal: a plain function.  Takes the request's L<CGI::Info> and says whether
the request looks like an SQL injection attempt.  The address that sent one is
remembered by the worker, so its later requests are refused without scanning
them again.  It is only a filter for noise, see L<Web::VWF::Blacklist>.  A
request of more than 8192 characters is not scanned.  There is nothing to check
without C<REMOTE_ADDR>.  When it returns true the status of the request has been
set to 403.

=head3 API SPECIFICATION

=head4 INPUT

	{ info => { type => 'object', isa => 'CGI::Info' } }

=head4 OUTPUT

	{ type => 'boolean' }

=head2 filter

Internal: a plain function, registered with L<Log::WarnDie>.  Called with a
warning, returns false for the few harmless ones that are not worth logging
(two missing optional modules under L<Net::OAuth> and L<NetAddr::IP>, and an
C<S_IFFIFO> message from Fcntl) and true for all the rest.

=head3 API SPECIFICATION

=head4 INPUT

	{ message => { type => 'string' } }

=head4 OUTPUT

	{ type => 'boolean' }

=cut

# Deferred shutdown handler: set the exit flag and, if we are between requests,
# flush caches and exit immediately.  If we are mid-request, the flag is checked
# after doit() returns so the in-flight response is sent cleanly.
sub sig_handler {
	$exit_requested = 1;
	$logger->trace('In sig_handler') if($logger);

	if(!$handling_request) {
		local $SIG{TERM} = local $SIG{USR1} = 'IGNORE';
		$logger->info('Shutting down') if($logger);
		# Flush the page-level response cache to disk before we exit.
		if($buffercache) {
			$buffercache->purge();
		}
		CHI->stats->flush();
		# Detach the dispatcher so that Log::WarnDie does not try to log
		# after the logger object has been destroyed.
		Log::WarnDie->dispatcher(undef);
		exit(0);
	}
}

# Purpose: copy a warning or fatal error to the script's .stderr file.
# Entry: the message.  Nothing is written before _init() has found $tmpdir.
# Exit: nothing useful; it never dies.
# Side effects: appends to the file, which every site with a script of this name
# shares, so it may well belong to another user.  autodie makes a failed open
# fatal, even inside an if, and a warning must not become a fatal error.
sub _append_stderr
{
	my $msg = shift;

	return unless($tmpdir);

	local $@;	# the caller may be in the middle of reporting an error
	eval {
		open(my $fout, '>>', File::Spec->catfile($tmpdir, "$script_name.stderr"));
		print {$fout} (($info ? $info->domain_name() : undef) // '(unknown host)'), ": $msg";
		close $fout;
	};
}

# Purpose: send STDERR to a file.
# Entry: the file's path.
# Exit: nothing useful; it never dies, because a worker that cannot write the
# file should still serve requests.  STDERR is then left as it was.
# Side effects: reopens STDERR for appending.
sub _redirect_stderr
{
	my $path = shift;

	eval {
		# Opened first, so that STDERR is not lost if this fails
		open(my $fh, '>>', $path);
		open(STDERR, '>&', $fh);
	};
}

# Purpose: drop the cached copy of a request that failed, so that it is never
# served to anyone else.  Only that one: emptying the whole cache let any client
# who could provoke an error do so at will.
# Entry: the response cache and the request's key, either of which may be undef.
# Exit: nothing useful.
# Side effects: removes the entry.
sub _forget_response
{
	my ($cache, $key) = @_;

	$cache->remove($key) if($cache && defined($key));
}

# Everything the framework needs before the first request: the bootstrap
# CGI::Info, the script's name and temporary directory, the configuration and the
# logger.  Called once, from run().  The handlers for warnings and fatal errors
# are installed first, so that a failure while setting up is reported rather
# than lost.
sub _init
{
	my $self = shift;

	return if($self->{initialised});
	$self->{initialised} = 1;

	# USR1 and TERM both trigger a clean shutdown; PIPE is silenced because a
	# broken client connection mid-response should not kill the worker.
	$SIG{USR1} = \&sig_handler;
	$SIG{TERM} = \&sig_handler;
	$SIG{PIPE} = 'IGNORE';

	# Catch all Perl warnings and mirror them to the per-script stderr log file
	# as well as to the structured logger.
	$SIG{__WARN__} = sub {
		my $msg = join '', @_;
		_append_stderr($msg);
		$logger->warn($msg) if($logger);
	};

	# Catch fatal errors.  The $^S guard prevents this handler from interfering
	# with Error.pm's try/catch blocks which use eval internally.
	$SIG{__DIE__} = sub {
		return if $^S;	# inside an eval - let the caller handle it
		my $msg = join '', @_;
		# Detach Log::WarnDie first so a logger error cannot cause infinite recursion.
		Log::WarnDie->dispatcher(undef);
		_append_stderr($msg);
		$logger->fatal($msg) if($logger);
		CORE::die @_;	# re-throw so the original die location is preserved
	};

	# Bootstrap CGI::Info before the FCGI accept loop so we can derive the script
	# name and temp directory for logging even before the first real request.
	$info = CGI::Info->new();
	$script_name = $self->{script_name} = basename($info->script_name(), @suffixlist);
	$tmpdir = $info->tmpdir();

	# When running under a real HTTP server, redirect STDERR to a per-script log
	# file in the temp directory so that die/warn messages are captured.
	if($ENV{'HTTP_USER_AGENT'}) {
		_redirect_stderr(File::Spec->catfile($tmpdir, "$self->{script_name}.stderr"));
	}

	# Register the log filter that suppresses known-harmless warnings.
	Log::WarnDie->filter(\&filter);

	# Derive the environment-variable prefix from the hostname (e.g. MY_SITE_)
	# so that per-domain config overrides can be passed as environment variables.
	$script_dir = $info->script_dir();
	$env_prefix = uc($info->host_name()) . '_';
	$env_prefix =~ tr/\./_/;	# dots in hostnames become underscores in env var names
	# Config::Abstraction returns nothing, rather than an object, when no file
	# matches the domain: a vhost that has not been given a config file yet, the
	# command line test in the POD, or CI, where the hostname is a container id.
	# That is not fatal, so the logger is built with no configuration and the
	# framework carries on with its defaults - dying here would take the site down
	# over a configuration file that is only there to describe it.  The reason is
	# reported once rather than on every request.
	$config_abstraction = Config::Abstraction->new(env_prefix => $env_prefix, flatten => 0, config_file => $info->domain_name(), config_dirs => ["$script_dir/../conf/", "$script_dir/../../conf"]);
	$logger = Log::Abstraction->new($config_abstraction ? $config_abstraction->all() : {});
	Log::WarnDie->dispatcher($logger);

	unless($config_abstraction) {
		$logger->warn('No configuration file for ', ($info->domain_name() // '(unknown host)'), " in $script_dir/../conf/ or $script_dir/../../conf; using the defaults");
	}
}

sub run
{
	my $self = shift;

	# A nested call means something has executed the page script again while
	# it was running or still compiling - for example a configuration reader
	# that took the script for its own configuration file and evaluated it.
	# Refuse, loudly, on STDERR: a die here would be swallowed by that reader's
	# eval, and carrying on would consume the server's requests.
	if($RUNNING || (${^GLOBAL_PHASE} ne 'RUN')) {
		print STDERR __PACKAGE__, '::run() called re-entrantly or during compilation (phase ',
			${^GLOBAL_PHASE}, '); is the script being read as its own configuration file?', "\n";
		return;
	}
	local $RUNNING = 1;

	$self->_init();

	# my $request = FCGI::Request($stdin, $stdout, $stderr);
	my $request = FCGI::Request();

	# --- Main FCGI request loop ---------------------------------------------------
	# Accept() blocks until the web server sends a new request.  It returns a
	# negative value when the server wants this worker to exit (e.g. graceful
	# shutdown), which breaks the loop naturally.
	while($handling_request = ($request->Accept() >= 0)) {
		# REMOTE_ADDR is absent when running from the command line for testing.
		# Switch to a verbose debug logger and single-shot mode in that case.
		unless($ENV{'REMOTE_ADDR'}) {
			my $timer = Timer::Simple->new();

			# Disable all caching so every run reflects the current templates.
			$ENV{'NO_CACHE'} = 1;

			# Map the LANG shell variable to the HTTP Accept-Language header so
			# that language detection works the same way it does in production.
			if((!defined($ENV{'HTTP_ACCEPT_LANGUAGE'})) && defined($ENV{'LANG'})) {
				my $lang = $ENV{'LANG'};
				$lang =~ s/\..*$//;	# strip encoding suffix (e.g. .UTF-8)
				$lang =~ tr/_/-/;	# POSIX uses _, HTTP uses -
				$ENV{'HTTP_ACCEPT_LANGUAGE'} = lc($lang);
			}

			Database::Abstraction::init({ logger => $logger });

			# Replace the production logger with a simple STDOUT printer.
			$logger = Log::Abstraction->new(logger => sub { print join(', ', @{$_[0]->{'message'}}), "\n" }, level => 'debug');
			Log::WarnDie->dispatcher($logger);
			$info->set_logger($logger);
			$self->_set_data_loggers($logger);

			# Enable full stack traces in Error.pm for command-line debugging.
			$Error::Debug = 1;
			try {
				$self->_doit(debug => 1);
			} catch Error with {
				my $msg = shift;
				warn "$msg\n", $msg->stacktrace();
				$logger->error($msg);
			};

			# Report wall-clock time taken for this command-line invocation.
			my @elapsed_time = $timer->hms();
			my $timetaken = int($elapsed_time[2] * 1000);
			$logger->info("$self->{script_name} completed in ${timetaken}ms");

			last;	# command-line mode is single-shot; exit the accept loop
		}

		# -- Live HTTP request --------------------------------------------------
		$requestcount++;
		$logger->info("Request $requestcount: ", $ENV{'REMOTE_ADDR'});

		# Propagate the current logger to all data-access objects that may emit
		# log messages during this request.
		$info->set_logger($logger);
		$self->_set_data_loggers($logger);

		# Dispatch the request.  Any unhandled Error.pm exception is caught here
		# so a single bad request cannot kill the FCGI worker process.
		try {
			$self->_doit(debug => 0);
		} catch Error with {
			my $msg = shift;
			$logger->error("$msg: ", $msg->stacktrace());
			_forget_response($buffercache, $self->{cache_key});
		};

		$request->Finish();

		$handling_request = 0;
		if($exit_requested) {
			last;
		}
		if($ENV{SCRIPT_FILENAME}) {
			if(-M $ENV{SCRIPT_FILENAME} < 0) {
				last;
			}
		}
	}
}

# --- doit() - per-request handler --------------------------------------------
# Called once per FCGI iteration.  Handles security checks, language detection,
# template dispatch, response caching, and access logging.
sub _doit
{
	my $self = shift;

	# Record the wall-clock start time so we can report request duration later.
	my $request_start = Timer::Simple->new();

	# CGI::Info caches state between calls; reset it so this request gets a
	# fresh view of the environment rather than stale values from the last one.
	CGI::Info->reset();

	# The key of this request's entry in the response cache, once there is one
	delete $self->{cache_key};

	my %params = (ref($_[0]) eq 'HASH') ? %{$_[0]} : @_;

	# $config is built once per process and reused.  We cannot build it before
	# the first Accept() because the domain name is not known until then.
	# So don't pass $info in since it was created before the connection
	# What new() was given that says where else to look for the configuration, or
	# what to put into it
	my %given = map { defined($self->{'params'}{$_}) ? ($_ => $self->{'params'}{$_}) : () }
		qw(config_directory config_file config);

	$config ||= Web::VWF::Config->new({
		%given,
		directory => $self->_directory(),
		logger => $logger,
		debug => $params{'debug'},
		# A throwaway CGI::Lingua is used here only to satisfy Web::VWF::Config;
		# the real, cache-backed instance is created further below.  It has to be
		# given the default languages rather than the site's configured ones:
		# this call is what reads the configuration, so the site's list is not
		# known yet.
		lingua => CGI::Lingua->new({ supported => [ @DEFAULT_SUPPORTED_LANGUAGES ], info => $info, logger => $logger })
	});

	# The site's own settings - its database directory, data modules, languages
	# and trusted addresses - are read from that configuration, once per process.
	$self->_site_setup($config);

	# deny_cloud() blocks all known cloud provider address ranges (AWS, GCP,
	# Azure) which generate almost no legitimate human traffic but are a
	# common origin for automated scanning.  Geo-blocking is a blunt
	# instrument but effective at reducing noise.  It is also why an address a
	# site allows here is still refused if its reverse DNS says it is in a cloud.
	$acl ||= CGI::ACL->new()
		->deny_cloud()
		->deny_country(country => Web::VWF::Blacklist->new(countries => $config->{'blacklist_countries'})->countries());

	foreach my $ip ($self->_config_list($config, 'allow_ips', @DEFAULT_ALLOW_IPS)) {
		$acl->allow_ip($ip);
	}

	unless(@valid_pages) {
		@valid_pages = $self->_valid_pages($config);
		%page_description = $self->_page_descriptions($config);
		%page_directory = $self->_page_directories($config, @valid_pages);
	}

	# These caches are created lazily on the first request and reused across the
	# FCGI accept loop to amortise the cost of cache initialisation.
	# The CGI::Info disc cache stores parsed request data across FCGI restarts.
	$self->{info_cache} ||= create_disc_cache(config => $config, logger => $logger, namespace => 'CGI::Info');

	my $options = {
		cache => $self->{info_cache},
		logger => $logger
	};

	# If syslog is configured, normalise the 'server' key to 'host' (the
	# Sys::Syslog convention) and pass the stanza to CGI::Info.
	my $syslog;
	if($syslog = $config->syslog()) {
		# It can also be a plain true value, which has no server to rename
		if((ref($syslog) eq 'HASH') && $syslog->{'server'}) {
			$syslog->{'host'} = delete $syslog->{'server'};
		}
		$options->{'syslog'} = $syslog;
	}
	# Rebuild $info now that we have a cache and the domain is known.
	$info = CGI::Info->new($options);
	$logger->debug('In doit - domain is ', $info->domain_name());

	# Lazily initialise the in-memory rate-limit counter store.
	$rate_limit_cache ||= create_memory_cache(config => $config, logger => $logger, namespace => 'rate_limit');

	# Use the real remote IP as the rate-limit key; fall back to 'unknown'
	# only in the unlikely event that REMOTE_ADDR is absent.
	my $client_ip = $ENV{'REMOTE_ADDR'} || 'unknown';

	# A successful CAPTCHA solve stores a short-lived bypass token in the cache.
	# While the token is present the client is exempt from rate-limit checks.
	my $captcha_bypass_key = "$self->{script_name}:captcha_bypass:$client_ip";
	my $has_captcha_bypass = $rate_limit_cache->get($captcha_bypass_key);

	# Allow the thresholds to be tuned via the config file; fall back to the
	# compile-time constants if the stanza is missing.
	my $max_requests = $config->{'security'}->{'rate_limiting'}->{'max_requests'} || $MAX_REQUESTS;
	my $max_requests_hard = $config->{'security'}->{'rate_limiting'}->{'max_requests_hard'} || ($max_requests * 1.5);

	# This client's count in the present rate-limit window, and what is left of
	# that window for the Retry-After header (RFC 9110 section 10.2.3)
	my $rate_limit_key = "$self->{script_name}:rate_limit:$client_ip";
	my $time_window = $config->{'security'}->{'rate_limiting'}->{'time_window'} || $TIME_WINDOW;
	my $window = _rate_window($rate_limit_cache, $rate_limit_key, duration_seconds($time_window));
	my $request_count = $window->{'count'};
	my $retry_after = $window->{'expires'} - time();

	# Check if this is a CAPTCHA verification attempt
	if ($info->param('g-recaptcha-response')) {
		unless(Web::VWF::CAPTCHA->can('new')) {
			require Web::VWF::CAPTCHA;
			Web::VWF::CAPTCHA->import();
		}

		my $recaptcha_config = $config->recaptcha();
		if ($recaptcha_config && $recaptcha_config->{enabled}) {
			my $captcha = Web::VWF::CAPTCHA->new(
				site_key => $recaptcha_config->{site_key},
				secret_key => $recaptcha_config->{secret_key},
				logger => $logger
			);

			if ($captcha->verify($info->param('g-recaptcha-response'), $client_ip)) {
				# CAPTCHA verified - grant bypass
				my $bypass_duration = $config->{'security'}->{'rate_limiting'}->{'captcha_bypass_duration'} || '300s';
				$rate_limit_cache->set($captcha_bypass_key, 1, $bypass_duration);
				$rate_limit_cache->remove($rate_limit_key);	# Reset the counter

				$logger->info("CAPTCHA verified for $client_ip - rate limit bypass granted");
				$has_captcha_bypass = 1;

				# Redirect the client back to the page they were trying to reach.
				# SECURITY - CRLF / header-injection defence:
				#   Both the page name and SCRIPT_NAME are interpolated into the
				#   Location header.  A raw %0d%0a sequence in either value would
				#   let an attacker inject arbitrary HTTP response headers
				#   (response-splitting / header-injection).
				#   Strip $redirect_page to a strict allowlist (word chars and
				#   hyphens only), and remove any embedded CR or LF from the
				#   server-supplied SCRIPT_NAME before building the header.
				my $redirect_page = $info->param('page') || 'index';
				$redirect_page =~ s/[^A-Za-z0-9_-]//g;

				# Also sanitize the server variable - it is attacker-influenced
				# in some reverse-proxy configurations.
				my $script = $ENV{SCRIPT_NAME} // '/cgi-bin/page.fcgi';
				$script =~ s/[\r\n]//g;

				$info->status(302);
				print "Status: 302 Found\r\n",
					"Location: ${script}?page=${redirect_page}\r\n\r\n";
				return;
			} else {
				$logger->warn("CAPTCHA verification failed for $client_ip");
				# Fall through to show CAPTCHA again
			}
		}
	}

	$vwflog ||= $config->vwflog() || File::Spec->catfile($info->logdir(), 'vwf.log');
	# Reader for the CSV access log, used by the meta_data page.
	# Created from the same path that vwflog() writes to, which needs $config.
	$self->{vwf_log} ||= Web::VWF::Data::vwf_log->new({
		directory => dirname($vwflog),
		filename => basename($vwflog),
		no_entry => 1,
		logger => $logger,
	});
	_discard_config_rows($self->{vwf_log});
	my $log = Class::Simple->new();

	# Stores things for a month or longer
	$lingua_cache ||= create_disc_cache(config => $config, logger => $logger, namespace => 'CGI::Lingua');

	# Language negotiation, offering the languages this site offers
	my $lingua = CGI::Lingua->new({
		supported => \@supported_languages,
		cache => $lingua_cache,
		info => $info,
		logger => $logger,
		debug => $params{'debug'},
		syslog => $syslog,
	});

	my $cachedir = Web::VWF::Utils::env_cache_dir() || $params{'cachedir'} || $config->{disc_cache}->{root_dir} || File::Spec->catfile($tmpdir, 'cache');

	# Count this request before the limits are applied, because the ones answered
	# with a CAPTCHA must count too or the hard limit is never reached.
	# $request_count stays the number before this one.  The expiry is the end of
	# the window that is already running, so that further requests do not put it
	# off.
	$window->{'count'}++;
	$rate_limit_cache->set($rate_limit_key, $window, { expires_at => $window->{'expires'} });

	# Rate limit by IP (unless bypassed)
	unless($has_captcha_bypass || grep { $_ eq $client_ip } @rate_limit_trusted_ips) {
		return if($self->_enforce_rate_limit(
			client_ip => $client_ip,
			request_count => $request_count,
			max_requests => $max_requests,
			max_requests_hard => $max_requests_hard,
			retry_after => $retry_after,
			cachedir => $cachedir,
			lingua => $lingua,
			vwflog => $vwflog,
			syslog => $syslog,
			log => $log,
			request_start => $request_start,
		));
	}

	# A request with no page parameter cannot be dispatched; send a 300
	# response listing the known valid pages instead.
	if(!defined($info->param('page'))) {
		$logger->info('No page given in ', $info->as_string());
		choose();
		return;
	}

	#  Multi-layer access control
	# Three independent checks are run in order of cheapness:
	#   1. CGI::ACL - cloud ranges, country blocks, explicit IP allow/deny.
	#   2. blacklisted() - in-process IP set built from prior SQL-injection attempts.
	#   3. Web::VWF::Allow - DShield feed, user-agent blacklist, throttler, IDS.
	if(my $remote_addr = $ENV{'REMOTE_ADDR'}) {
		my $reason;
		if($acl->all_denied(lingua => $lingua)) {
			$reason = 'Denied by CGI::ACL';
		} elsif(blacklisted($info)) {
			$reason = 'Blacklisted for attempting to break in';
		} else {
			# Web::VWF::Allow may throw an Error object when it blocks a request.
			# Catch it here so the 403 response is sent rather than propagating.
			try {
				unless(Web::VWF::Allow::allow({
					info   => $info,
					lingua => $lingua,
					logger => $logger,
					cache  => $rate_limit_cache,
					config => $config,
				})) {
					$reason = 'Blocked by Web::VWF::Allow';
				}
			} catch Error with {
				$reason = shift;
			};
		}
		if($reason) {
			# Return a minimal plain-text 403 - no template rendering so that
			# a blocked attacker receives no information about site structure.
			send_error(status => 403, body => "Access Denied\n");
			$logger->info("$remote_addr: access denied: $reason");
			$info->status(403);
			$self->_vwflog($vwflog, $info, $lingua, $syslog, $reason, $log, $request_start);
			return;
		}
	}

	# -- FCGI::Buffer setup ------------------------------------------------
	# FCGI::Buffer post-processes the output: compresses it, generates an ETag
	# and Last-Modified header, and serves a 304 Not Modified when appropriate.
	my $args = {
		generate_etag => 1,
		generate_last_modified => 1,
		compress_content => 1,
		generate_304 => 1,
		info => $info,
		optimise_content => 1,
		logger => $logger,
		# lint_content runs HTML::Tidy on the output; enable in debug mode or
		# when explicitly requested via the lint_content query parameter.
		lint_content => $info->param('lint_content') // $params{'debug'},
		lingua => $lingua
	};

	if((!$info->is_search_engine()) && $config->root_dir() &&
	   ($info->param('page') ne 'home') &&
	   ((!defined($info->param('action'))) || ($info->param('action') ne 'send'))) {
		$args->{'save_to'} = {
			directory => File::Spec->catfile($config->root_dir(), 'save_to'),
			ttl => 3600 * 24,
			create_table => 1
		};
	}

	my $fb = FCGI::Buffer->new()->init($args);

	if($fb->can_cache()) {
		my $cache_key = join('/',
			'FCGI::Buffer',
			$info->browser_type(),
			$info->domain_name(),
			$self->{script_name},
			$info->as_string(),
			$lingua->language()
		);
		$cache_key =~ s/;string=%5Bobject%20HTMLInputElement%5D//;
		$cache_key =~ s/;string=\[object HTMLInputElement\]//;
		if($info->param('location')) {
			$cache_key .= '/' . $info->param('location');
		}
		$logger->debug("enabling cache key $cache_key");

		$buffercache ||= create_disc_cache(config => $config, logger => $logger, namespace => $self->{script_name}, root_dir => $cachedir);
		$self->{cache_key} = $cache_key;
		$fb->init(
			cache_key => $cache_key,
			cache => $buffercache,
			# generate_304 => 0,
			cache_duration => '1 day',
		);
		if($fb->is_cached()) {
			return;
		}
	}

	# $display holds the instantiated Web::VWF::Display subclass when the page is
	# found; $invalidpage is set when the page name is invalid or unloadable.
	my $display;
	my $invalidpage;

	# Arguments forwarded to every Web::VWF::Display subclass constructor
	$args = {
		cachedir => $cachedir,
		info => $info,
		logger => $logger,
		lingua => $lingua,
		config => $config,
		# A page looks for a configuration directory of its own.  config_file and
		# config reach it as part of $config
		(exists($given{'config_directory'}) ? (config_directory => $given{'config_directory'}) : ()),
		log => $log
	};

	# -- Page dispatch ------------------------------------------------------
	# The outer block eval catches any exception thrown during module loading
	# or display-object construction, setting $@ for inspection below.
	eval {
		my $page = $info->param('page');

		# Strip URL fragment identifiers - the server never needs them.
		$page =~ s/#.*$//;

		# Reject backslashes: no legitimate page name contains one, and
		# they have historically been used to probe Windows path traversal.
		$page =~ s/\\//g;

		if($page =~ /\//) {
			# A slash in the page name indicates an attempt to traverse
			# directories (e.g. page=/etc/passwd or page=http://evil.com).
			$logger->info("Blocking '/' in $page");
			$info->status(403);
			$log->status(403);
			$invalidpage = 1;
		} else {
			# Strip every non-word character so that the page name can only
			# contain [A-Za-z0-9_] - safe to use as a Perl package suffix.
			$page =~ s/\W//g;
			$page =~ s/\s//g;
		}

		if($invalidpage) {
			# Already rejected above
		} elsif(!grep { $_ eq $page } @valid_pages) {
			# Only pages on the allow-list are loaded, so that no other
			# Web::VWF::Display::* module that happens to be on @INC (e.g. under
			# ~/lib/perl5) can be reached from the query string.
			$logger->info("Unknown page $page");
			$invalidpage = 1;
			if($info->status() == 200) {
				$info->status(404);
			}
		} else {
			my $display_module = "Web::VWF::Display::$page";

			$logger->debug("doit(): Loading module $display_module from ", $page_directory{$page} // '@INC');
			unless($display_module->can('new')) {
				# String-eval elimination:
				#   The original code used eval "require $display_module" which is a
				#   string eval on a user-derived value.  Although $page has been
				#   stripped of \W characters, a Unicode or locale edge-case could
				#   allow a bypass.  Module::Runtime::require_module() loads a module
				#   by name using a block eval internally, with no string-eval surface.
				#
				# A page with a directory is loaded from its file there instead
				# of from @INC.  Its name has been checked against the valid
				# pages, which are \w+ only, so the path cannot leave the
				# directory.
				if(my $dir = $page_directory{$page}) {
					my $file = File::Spec->catfile($dir, "$page.pm");
					eval { -f $file or die "No such file $file\n"; require $file };
				} else {
					eval { require_module($display_module) };
				}
				$display_module->import() unless $@;
			}
			if($@) {
				$logger->debug("Failed to load module $display_module: $@");
				$logger->info("Unknown page $page");
				$invalidpage = 1;
				if($info->status() == 200) {
					$info->status(404);
				}
			} else {
				# use Class::Inspector;
				# my $methods = Class::Inspector->methods($display_module);
				# print "$display_module exports ", join(', ', @{$methods}), "\n";
				$display = do {
					eval { $display_module->new($args) };
				};
				if(!defined($display)) {
					if($@) {
						$logger->warn("$display_module->new(): $@");
					} else {
						$logger->notice("Can't instantiate page $page");
					}
					$invalidpage = 1;
					if($info->status() == 200) {
						$info->status(404);
					}
				} elsif(!$display->can('as_string')) {
					$logger->warn("Problem understanding $page");
					undef $display;
				}
			}
		}
	};

	my $error = $@;
	if($error) {
		if($info->status() == 429) {
			$logger->notice($error);
		} else {
			$logger->error($error);
		}
		$display = undef;
	}

	if(defined($display)) {
		# A request is logged after its page is made, so on a new site, or after
		# the log has been rotated away, there is no file for meta_data to read.
		# Failing to make one must not stop pages that never look at it.
		eval { _create_vwflog($vwflog) };
		$self->_report_failure('vwf.log', "Can't create $vwflog: $@") if($@);

		# Pass in handles to the databases: the site's own data handles, under
		# the name each was declared with, and the access log, which the
		# framework reads from the log it writes.
		print $display->as_string({
			cachedir => $cachedir,
			config => $config,
			databasedir => $database_dir,
			database_dir => $database_dir,
			%data,
			vwf_log => $self->{vwf_log},
		});
		$self->_vwflog($vwflog, $info, $lingua, $syslog, '', $log, $request_start);
	} elsif($invalidpage) {
		if($info->status() == 429) {
			# Throttled by Web::VWF::Display
			my $interval = $config->{'throttle'}->{'interval'} // $Web::VWF::Throttle::DEFAULT_INTERVAL;
			send_error(status => 429, body => "Too many requests - try again later\n", headers => "Retry-After: $interval\n", buffered => 1);
			$self->_vwflog($vwflog, $info, $lingua, $syslog, 'Throttled', $log, $request_start);
		} else {
			choose();
			$self->_vwflog($vwflog, $info, $lingua, $syslog, 'Unknown page', $log, $request_start);
		}
		return;
	} else {
		$logger->debug('disabling cache');
		$fb->init(
			cache => undef,
		);
		# Handle errors gracefully
		my ($status, $body);
		if($error eq 'Unknown page to display') {
			($status, $body) = (400, "I don't know what you want me to display.\n");
		} elsif($error =~ /Can\'t locate .* in \@INC/) {
			$logger->error($error);
			($status, $body) = (500, "Software error - contact the webmaster\n");
		} elsif(($info->status() == 200) || ($info->status() == 403)) {
			# No permission to show this page
			($status, $body) = (403, "Access Denied\n");
		} else {
			$status = $info->status();
			$body = "Page unavailable - something is wrong at your end, please fix and try again\n";
		}
		send_error(status => $status, body => $body, buffered => 1);
		$log->status($status);
		$self->_vwflog($vwflog, $info, $lingua, $syslog, $error ? $error : 'Access denied', $log, $request_start);
		throw Error::Simple($error ? $error : $info->as_string());
	}
}

# Purpose: answer a client that is over a rate limit.  Over the soft limit it is
# shown the CAPTCHA, if reCAPTCHA is enabled.  Over the hard limit it is sent a
# 429, with the CAPTCHA if that can be shown.
# Entry: what _doit() knows of the request: client_ip, request_count (requests
# before this one), max_requests, max_requests_hard, retry_after, cachedir,
# lingua, vwflog, syslog, log and request_start.
# Exit: 1 if a response has been sent, 0 if the request is to be served.
# Side effects: prints the response and writes the access log.
sub _enforce_rate_limit
{
	my ($self, %request) = @_;

	my ($client_ip, $count) = @request{qw(client_ip request_count)};
	my $hard = ($count >= $request{'max_requests_hard'}) ? 1 : 0;
	return 0 unless($hard || ($count >= $request{'max_requests'}));

	my $recaptcha_config = $config->recaptcha();
	my $captcha_enabled = $recaptcha_config && $recaptcha_config->{enabled};
	# Under the hard limit there is nothing to do but offer the CAPTCHA
	return 0 unless($hard || $captcha_enabled);

	if($hard) {
		$logger->warn("Hard rate limit exceeded for $client_ip ($count requests)");
	} else {
		$logger->info("Soft rate limit exceeded for $client_ip ($count requests) - CAPTCHA challenge issued");
	}

	my $display;
	if($captcha_enabled) {
		$info->status(429);

		unless(Web::VWF::Display::captcha->can('new')) {
			require Web::VWF::Display::captcha;
			Web::VWF::Display::captcha->import();
		}
		$display = Web::VWF::Display::captcha->new({
			cachedir => $request{'cachedir'},
			info => $info,
			logger => $logger,
			lingua => $request{'lingua'},
			config => $config,
		});
		# Not an error: new() refuses clients on purpose, for example when its
		# own throttle has tripped
		$logger->info("Unable to show captcha page - request count = $count") unless($display);
	}

	my $reason;
	if($display) {
		print 'Status: 429 ', HTTP::Status::status_message(429), "\n" if($hard);
		print $display->as_string({
			'Retry-After' => $request{'retry_after'},
			Retry_After => $request{'retry_after'},
			hard_block => $hard,
			request_count => $count,
		});
		$reason = ($hard ? 'Hard' : 'Soft') . ' rate limit - CAPTCHA shown';
	} else {
		# Something must still be sent, or the web server reports a 500
		send_error(status => 429, body => "Too many requests - try again later\n", headers => "Retry-After: $request{retry_after}\n");
		$reason = $hard ? 'Hard rate limit' : 'Soft rate limit - CAPTCHA not shown';
	}

	$self->_vwflog($request{'vwflog'}, $info, $request{'lingua'}, $request{'syslog'}, $reason, $request{'log'}, $request{'request_start'});
	return 1;
}

# Send a 300 Multiple Choices response listing the pages this site serves.
# Called when the ?page= parameter is absent or the requested page is unknown.
sub choose
{
	$logger->info('Called with no page to display') if($logger);
	return unless($info);

	my $status = $info->status();

	# If the status is already non-200 (e.g. 404 set by the caller), relay
	# that status rather than overriding it with a 300.  That only happens
	# for an invalid page, after FCGI::Buffer has been set up, and it sends
	# the Status line from $info->status() itself.
	return if($status != 200);

	print "Status: 300 Multiple Choices\n",
		"Content-type: text/plain\n";

	$info->status(300);

	# Include a Last-Modified header based on the script's mtime so that
	# caches and conditional-GET clients can revalidate efficiently.
	if(my $path = $info->script_path()) {
		require HTTP::Date;
		HTTP::Date->import();

		my @statb = stat($path);
		my $mtime = $statb[9];
		print 'Last-Modified: ', HTTP::Date::time2str($mtime), "\n";
	}

	print "\n";

	# RFC 7231 section 4.3.2: a HEAD response must not include a body.
	unless($ENV{'REQUEST_METHOD'} && ($ENV{'REQUEST_METHOD'} eq 'HEAD')) {
		# The same list that doit() allows, so the two cannot differ
		print map {
			"/cgi-bin/page.fcgi?page=$_" . (length($page_description{$_} // '') ? " - $page_description{$_}" : '') . "\n"
		} @valid_pages;
	}
}

=head1 send_error

Internal: a plain function.  Sends a short plain-text error response, and
records the status in the request's L<CGI::Info>.  Takes a hash or a hashref:

=over 4

=item C<status>

The HTTP status code.  Required.

=item C<body>

The text to send.  It is not sent for C<HEAD>.

=item C<headers>

Extra header lines, each ending in a newline, such as C<Retry-After>.

=item C<buffered>

True once L<FCGI::Buffer> is capturing the output: it sends the C<Status> line
itself, so this does not.

=back

=head2 API SPECIFICATION

=head3 INPUT

	{
		status => { type => 'integer', min => 100, max => 599 },
		body => { type => 'string', optional => 1 },
		headers => { type => 'string', optional => 1 },
		buffered => { type => 'boolean', optional => 1 },
	}

=head3 OUTPUT

	{ type => 'integer', value => 1 }

=cut

sub send_error
{
	my $args = Params::Get::get_params('status', @_);
	my $status = $args->{'status'};

	$info->status($status);

	print 'Status: ', $status, ' ', HTTP::Status::status_message($status), "\n" unless($args->{'buffered'});
	print $args->{'headers'} // '',
		"Content-type: text/plain\n",
		"Pragma: no-cache\n\n";

	# RFC 9110 section 9.3.2: a HEAD response must not include a body.
	my $is_head = $ENV{'REQUEST_METHOD'} && ($ENV{'REQUEST_METHOD'} eq 'HEAD');
	print $args->{'body'} if(defined($args->{'body'}) && !$is_head);

	return 1;
}

# A list-valued setting: what the configuration file says about it, or the
# caller's defaults when it says nothing about it.  A list can be written as one
# string of values separated by commas or spaces, which is what the plain form
# of a configuration file gives, or as an element with one child per value,
# which is what an XML file gives; both are read, so an XML file can hold a list
# in whichever of the two ways reads better.  The values are returned as they
# were written and in the order they were written, with repetitions dropped, and
# a setting that is present but empty means no values at all - so that a site can
# say "none" as well as saying nothing.
sub _config_list
{
	# The invocant is not used: the setting and its defaults are all this needs.
	my (undef, $config, $key, @defaults) = @_;

	my $value = $config->{$key};
	return @defaults unless(defined($value));

	my @values;
	if(ref($value) eq 'HASH') {
		# One child per value; the names of the children are not used
		foreach my $child (values %{$value}) {
			push(@values, ref($child) eq 'ARRAY' ? @{$child} : $child);
		}
	} elsif(ref($value) eq 'ARRAY') {
		@values = @{$value};
	} else {
		@values = split /[\s,]+/, $value;
	}

	my %seen;
	return grep { defined($_) && length($_) && !$seen{$_}++ } @values;
}

# The <display> setting, named after the Web::VWF::Display directory the pages
# live in.  A site written before the rename used <pages>, which is still read
# when there is no <display>.
sub _display_setting
{
	my $config = shift;

	return $config->{'display'} // $config->{'pages'};
}

# The pages the site's configuration file declares, as a list of
# { name => ..., description => ... } in the order they were written:
#	<display>
#		<page><name>states</name><description>About the U.S. states</description></page>
#		<directory>/path/to/pages</directory>
#	</display>
# A <directory> in <display> is where the page modules are looked for, and the
# list of pages when there are no <page>s (see _valid_pages); one in a <page>
# is where that page's module is, and beats the one in <display>.  One <page> is read as a hash and several as an array, so both are handled.
# The old form, a single string of names (<pages>index, meta_data</pages>), is
# still read, with no descriptions, so existing sites keep working.  A page
# without a usable name is dropped, and so is a repeated one, since the same
# file can be loaded more than once when the configuration is merged.
sub _config_pages
{
	my (undef, $config) = @_;

	return _config_entries(_display_setting($config), 'page');
}

# The common reader for a setting that is a list of named things, each with an
# optional description and directory: the elements called $item inside $setting
# (a hash), or the array or string of names of the old form.  Returns
# { name, description, directory } hashes, in order, without repetitions.
sub _config_entries
{
	my ($setting, $item) = @_;

	return unless(defined($setting));

	my @entries;
	if(ref($setting) eq 'HASH') {
		my $found = $setting->{$item};
		return unless(defined($found));
		@entries = (ref($found) eq 'ARRAY') ? @{$found} : ($found);
	} elsif(ref($setting) eq 'ARRAY') {
		@entries = @{$setting};
	} else {
		@entries = split /[\s,]+/, $setting;
	}

	my (%seen, @found);
	foreach my $entry (@entries) {
		next unless(defined($entry));
		my ($name, $description, $directory) = (ref($entry) eq 'HASH') ? @{$entry}{qw(name description directory)} : ($entry, undef, undef);
		next unless(defined($name) && !ref($name) && length($name));
		next if($seen{$name}++);
		push @found, {
			name => $name,
			description => (defined($description) && !ref($description)) ? $description : '',
			directory => (defined($directory) && !ref($directory)) ? $directory : '',
		};
	}
	return @found;
}

# The pages that ?page= may load.  Sites declare them in the config file (see
# _config_pages); otherwise every *.pm in the page directory is allowed, except
# captcha, which only the rate limiter shows.  The page directory is
# <display><directory>, or ../lib/Web/VWF/Display next to this script.
sub _valid_pages
{
	my $self = shift;
	my $config = shift;

	my @pages = map { $_->{'name'} } $self->_config_pages($config);
	return grep { /\A\w+\z/ } @pages if(@pages);

	# <display><directory> overrides where the page modules are looked for.
	# Only the default has the framework's own hard-coded layout.
	my $dir = $self->_pages_directory($config);
	unless(defined($dir)) {
		# The default layout, used when the site has no display setting.  It is the
		# one place the framework assumes where its pages are.
		$dir = File::Spec->catdir($script_dir, File::Spec->updir(), 'lib', 'Web', 'VWF', 'Display');
	}
	# The list is built first rather than returned from inside sort(): a sort
	# that is returned directly takes the caller's context, and sort in scalar
	# context has no defined meaning.
	my @found = sort(grep { $_ ne 'captcha' } map { basename($_, '.pm') } glob(File::Spec->catfile($dir, '*.pm')));
	return @found;
}

# A directory from the configuration, made absolute: a relative one is taken
# from the script's directory, as the default is.  Undef if there isn't one.
sub _resolve_directory
{
	my $directory = shift;

	# An explicit undef, not a bare return: this is used inside map, where an
	# empty list would unbalance the hash being built
	return undef unless(defined($directory) && !ref($directory) && length($directory));	## no critic (ProhibitExplicitReturnUndef)
	return File::Spec->file_name_is_absolute($directory) ? $directory : File::Spec->catdir($script_dir, $directory);
}

# <display><directory>, resolved, or undef
sub _pages_directory
{
	my (undef, $config) = @_;

	my $display = _display_setting($config);
	return unless(ref($display) eq 'HASH');
	return _resolve_directory($display->{'directory'});
}

# name => directory for each of the given pages whose module is not simply in
# @INC: the page's own <directory>, else <display><directory> if there is one.
sub _page_directories
{
	my ($self, $config, @pages) = @_;

	my $default = $self->_pages_directory($config);
	my %own = map { $_->{'name'} => _resolve_directory($_->{'directory'}) } $self->_config_pages($config);

	my %directory;
	foreach my $page (@pages) {
		my $dir = $own{$page} // $default;
		$directory{$page} = $dir if(defined($dir));
	}
	return %directory;
}

# name => description for each page the configuration describes
sub _page_descriptions
{
	my ($self, $config) = @_;

	return map { $_->{'name'} => $_->{'description'} } grep { length($_->{'description'}) } $self->_config_pages($config);
}

# Whether the site named a database directory itself, rather than taking the
# default, which decides how serious it is for the directory to be missing
sub _database_directory_is_set
{
	my (undef, $config) = @_;

	my $databases = $config->{'databases'};
	return 1 if(ref($databases) eq 'HASH' && defined(_resolve_directory($databases->{'directory'})));
	return $config->{'database_dir'} ? 1 : 0;
}

# The directory the site's data files (CSV, XML, SQLite) are in:
#	<databases><directory>/path/to/files</directory></databases>
# else the old <database_dir>, else ../databases beside the script.  Data drivers are
# looked for here unless <data> says otherwise.
sub _database_directory
{
	my (undef, $config) = @_;

	my $databases = $config->{'databases'};
	my $directory = (ref($databases) eq 'HASH') ? _resolve_directory($databases->{'directory'}) : undef;
	return $directory // $config->{'database_dir'} || File::Spec->catdir($script_dir // File::Spec->curdir(), File::Spec->updir(), $DEFAULT_DATABASE_DIR);
}

# The database directory, and a message in the log about it: info when it is there,
# notice when only the default is missing (a site may have no data files at all; the
# drivers it declares itself are still tried and report their own failure), and an
# error when the site named a directory that is not there, which is a mistake.
sub _check_database_directory
{
	my ($self, $config, $logger) = @_;

	my $directory = $self->_database_directory($config);
	if(-d $directory) {
		$logger->info('Reading databases from ', $directory);
	} elsif($self->_database_directory_is_set($config)) {
		$logger->error("The databases directory $directory does not exist");
	} else {
		$logger->notice("No databases directory $directory: assuming there are no data files");
	}
	return $directory;
}

# The data drivers (Database::Abstraction subclasses) the site declares, as a list of
# { name, module, description, file, soft } in the order they were written:
#	<data>
#		<directory>/path/to/drivers</directory>
#		<driver>
#			<name>states</name>
#			<description>List of data about the U.S. states</description>
#			<directory>/path/to/states/driver</directory>
#		</driver>
#	</data>
# <databases> says where the data files are and <data> where the drivers that read
# them are.  (<data> as a top-level key is also handed to Database::Abstraction as
# a constructor argument, which _site_setup() undoes.)
# name is what the page is given (lower-cased last part), module the class, and
# file where its .pm file is, or undef to find the class in @INC.  A <directory>
# in a <driver> beats the one in <data>, which beats the database directory, the
# default.  Only the <driver> one is strict: a driver that is not in the others is
# looked for in @INC, so a site need not copy this distribution's own drivers into
# its data directory.
# What is declared, in order of preference:
#	1. the <driver> elements;
#	2. the old <data_modules>index, states</data_modules> string, which is also
#	   how a site says "none" by leaving it empty;
#	3. every *.pm in the <data> directory, or failing that in the database directory;
#	4. the default, Web::VWF::Data::index.
# A name with no :: is one of this distribution's own, so index is
# Web::VWF::Data::index; a name that has :: is used as written, which is how a
# site names its own modules.  The file looked for in a directory is named for
# the last part of the class, whichever way the class was written.
sub _data_modules
{
	my ($self, $config) = @_;

	my $data = $config->{'data'};
	my $named_dir = (ref($data) eq 'HASH') ? _resolve_directory($data->{'directory'}) : undef;
	my $default_dir = $named_dir // $self->_database_directory($config);

	my @entries = _config_entries($data, 'driver');
	unless(@entries) {
		if(defined($config->{'data_modules'})) {
			@entries = map { +{ name => $_, description => '', directory => '' } } $self->_config_list($config, 'data_modules');
		} else {
			@entries = map { +{ name => $_, description => '', directory => '' } } sort(map { basename($_, '.pm') } glob(File::Spec->catfile($default_dir, '*.pm')));
			unless(@entries) {
				# Nothing declared and nothing in the directory.  The built-in
				# driver reads files from the databases directory, so with no
				# such directory the site has no data files and needs no driver
				# (its own access log is read by vwf_log, which is separate).
				# A directory the site named that is missing is a mistake, which
				# the driver then reports.
				return () unless(-d $default_dir || $self->_database_directory_is_set($config));
				# This distribution's own, from @INC
				return map { +{ name => lc((split(/::/, $_))[-1]), module => $_, description => '', file => undef } } @DEFAULT_DATA_MODULES;
			}
		}
	}

	my @modules;
	foreach my $entry (@entries) {
		my $module = ($entry->{'name'} =~ /::/) ? $entry->{'name'} : "Web::VWF::Data::$entry->{'name'}";
		my $last = (split(/::/, $module))[-1];
		my $own = _resolve_directory($entry->{'directory'});
		my $dir = $own // $default_dir;
		push @modules, {
			name => lc($last),
			module => $module,
			description => $entry->{'description'},
			file => File::Spec->catfile($dir, "$last.pm"),
			soft => defined($own) ? 0 : 1,
		};
	}
	return @modules;
}

# Read the settings this site declares, once per process, and act on them: open
# the database directory it names, load the data modules it names and give the
# pages the languages and addresses it names.  Everything left unsaid keeps the
# default it had when these values were written into this script.
sub _site_setup
{
	my $self = shift;
	my $config = shift;

	return if($self->{site_ready});
	# The configuration, the database directory, the
	# data handles and these lists last for the life of the process, not for one
	# request.

	$self->{site_ready} = 1;

	# Where the site's own databases are.  Database::Abstraction reads them, and
	# the pages are told the directory as databasedir and database_dir.
	$database_dir = $self->_check_database_directory($config, $logger);

	# <databases><database> was how a site declared its drivers before 0.004.0.
	# It is no longer read, so say so rather than leaving the pages without data.
	if(ref($config->{'databases'}) eq 'HASH' && exists($config->{'databases'}{'database'})) {
		$logger->warn('<databases><database> is no longer read: declare each driver as <data><driver>');
	}

	Database::Abstraction::init({
		cache => CHI->new(driver => 'Memory', datastore => {}),
		cache_duration => '1 day',
		directory => $database_dir,
		logger => $logger
	});

	# The languages the site offers.  CGI::Lingua negotiates within this list, so
	# listing a language is what makes that language's templates reachable.
	@supported_languages = $self->_config_list($config, 'supported_languages', @DEFAULT_SUPPORTED_LANGUAGES);

	# Addresses exempt from rate limiting
	@rate_limit_trusted_ips = $self->_config_list($config, 'rate_limit_trusted_ips', @DEFAULT_RATE_LIMIT_TRUSTED_IPS);

	# The site's data modules (see _data_modules).  Each is loaded, constructed
	# with ->new() and given to every page under the last part of its name,
	# lower-cased: Web::VWF::Data::index arrives at a page as index, and a
	# site's own Bands::Data::bands as bands.
	foreach my $database ($self->_data_modules($config)) {
		my $module = $database->{'module'};
		my $handle;
		eval {
			if(defined($database->{'file'}) && (-f $database->{'file'} || !$database->{'soft'})) {
				# From the directory the site gave, not from @INC
				-f $database->{'file'} or die "No such file $database->{'file'}\n";
				require $database->{'file'};
			} else {
				# No directory given, or only the database directory by default
				# and the driver is not in it
				require_module($module);
			}
			$module->import() if($module->can('import'));
			$handle = $module->new();
			_discard_config_rows($handle);
		};
		if(!defined($handle)) {
			# A module the site named that cannot be loaded is reported and
			# skipped rather than taking the site down: it is a setting now, so
			# getting it wrong should not stop the pages that do not need it.
			$logger->error("Can't load data module $module: $@");
			next;
		}

		my $name = $database->{'name'};
		$handle->set_logger($logger) if($handle->can('set_logger'));
		$data{$name} = $handle;
		$logger->debug("Data module $module is available to pages as \$$name", length($database->{'description'}) ? ": $database->{'description'}" : '');
	}

	return 1;
}

# <data> is a top-level configuration key, so a Database::Abstraction handle
# built while the site configures it takes the setting for the rows of its table,
# and then never opens its file ("Where did the data come from?").  Discard them
# so that the handle reads its own file.  Every handle this module makes needs it.
sub _discard_config_rows
{
	my $handle = shift;

	delete $handle->{'data'} if(Scalar::Util::blessed($handle) && exists($handle->{'data'}));
	return $handle;
}

# Give the current logger to every data handle.  This runs before each request,
# since command-line mode replaces the logger; the handles themselves are made
# once, by _site_setup().
sub _set_data_loggers
{
	my $self = shift;
	my $logger = shift;

	foreach my $handle (values %data) {
		$handle->set_logger($logger) if($handle->can('set_logger'));
	}
	$self->{vwf_log}->set_logger($logger) if($self->{vwf_log});
}

# The rate-limit window that a client is in: { count => requests so far,
# expires => when the window ends }.  A new, empty, window starts when there is
# none or the old one has ended.  A bare number, which 0.004.2 and earlier
# stored under the same key, counts as none.
sub _rate_window
{
	my($cache, $key, $seconds) = @_;

	my $window = $cache->get($key);
	return $window if((ref($window) eq 'HASH') && ($window->{'expires'} > time()));

	return { count => 0, expires => time() + $seconds };
}

# Convert a CHI-style duration ('60s', '2 minutes', '90') to whole seconds
sub duration_seconds
{
	my $duration = shift;

	return $duration if($duration =~ /\A\d+\z/);

	require Time::Duration::Parse;

	my $seconds = eval { Time::Duration::Parse::parse_duration($duration) };
	if(!defined($seconds)) {
		$logger->warn("Can't parse duration '$duration', using 60 seconds") if($logger);
		return 60;
	}
	return int($seconds);
}

# Check whether the current request looks like a SQL injection attempt.
# IPs that trigger a match are added to the in-process %blacklisted_ip set so
# that subsequent requests from the same IP are rejected without re-scanning.
sub blacklisted
{
	if(my $remote = $ENV{'REMOTE_ADDR'}) {
		my $info = shift;

		# Fast path: this IP was already blacklisted earlier in this process
		# lifetime; no need to re-scan the request string.
		if($blacklisted_ip{$remote}) {
			$info->status(403);
			return 1;
		}

		if(my $string = $info->as_string()) {
			# Hard length cap: skip pattern matching entirely on absurdly long
			# inputs.  Even bounded quantifiers like {1,200} iterate many times
			# across a 1 MB string, so cap before we run any regex.
			return 0 if length($string) > 8192;

			# SECURITY - ReDoS defence:
			#   The original patterns used greedy .+ between SQL keywords, which
			#   causes catastrophic (exponential) backtracking when an attacker
			#   sends a string that contains the opening keyword but not the
			#   closing one (e.g. thousands of chars after SELECT with no AND).
			#   All .+ quantifiers are replaced with the bounded class [^;]{0,N}:
			#     - the semicolon is a natural SQL statement terminator so it is
			#       a safe anchor that real SQL injection never crosses, and
			#     - the explicit upper bound caps backtracking to O(N) steps.
			#   Word-boundary assertions (\b) also eliminate false positives on
			#   ordinary words that happen to contain the substring.
			if(   ($string =~ /SELECT\b[^;]{0,500}\bAND\b/i)
			   || ($string =~ /ORDER\s+BY\s/i)
			   || ($string =~ /\bOR\s+NOT\b/i)
			   || ($string =~ /\bAND\s+\d+=\d+/i)
			   || ($string =~ /\bTHEN\b[^;]{0,200}\bELSE\b[^;]{0,200}\bEND\b/i)
			   || ($string =~ /\bAND\b[^;]{0,200}\bSELECT\b/i)
			   || ($string =~ /\sAND\s[^;]{0,100}\sAND\s/i)
			   || ($string =~ /\bAND\s+CASE\s+WHEN\b/i)) {
				$blacklisted_ip{$remote} = 1;
				$info->status(403);
				return 1;
			}
		}
	}
	return 0;
}

# False positives we don't need in the logs
sub filter
{
	# return 0 if($_[0] =~ /Can't locate Net\/OAuth\/V1_0A\/ProtectedResourceRequest.pm in /);
	# return 0 if($_[0] =~ /Can't locate auto\/NetAddr\/IP\/InetBase\/AF_INET6.al in /);
	# return 0 if($_[0] =~ /S_IFFIFO is not a valid Fcntl macro at /);

	return 0 if $_[0] =~ /Can't locate (Net\/OAuth\/V1_0A\/ProtectedResourceRequest\.pm|auto\/NetAddr\/IP\/InetBase\/AF_INET6\.al) in |S_IFFIFO is not a valid Fcntl macro at /;
	return 1;
}

# Escape a single value for safe inclusion in a double-quoted CSV field.
# Follows RFC 4180 section 2.7 and additionally neutralises spreadsheet formulas.
sub _csv_escape
{
	my $v = shift // '';

	# RFC 4180: a double-quote inside a quoted field is represented by two
	# double-quote characters.  Without this, one embedded " would break the
	# column boundary and corrupt every subsequent field on the row.
	$v =~ s/"/""/g;

	# SECURITY - CSV formula injection defence:
	#   Spreadsheet applications (Excel, LibreOffice Calc) interpret cell values
	#   that begin with = + - @ TAB or CR as formulas.  An attacker who controls
	#   a logged field (e.g. the page parameter) could inject =cmd|'/C calc'!A0.
	#   Prefix such values with a single-quote to force literal interpretation.
	$v =~ s/^([=+\-@\t\r])/'$1/;

	return $v;
}

# vwf.log and syslog take bytes: given a character string, print warns "Wide
# character" and Sys::Syslog dies.  The query string, the warnings and the
# message can all hold such characters, so encode character strings as UTF-8.
# Byte strings that are already UTF-8 are left alone, which is why the file is
# not simply opened with an encoding layer: that would encode them twice.  A byte
# string that is not valid UTF-8 can only be Latin-1 (or noise), and is encoded.
sub _utf8_bytes
{
	my $value = shift;

	return $value unless(defined($value));
	$value = "$value" if(ref($value));	# e.g. an Error object

	my $copy = $value;
	utf8::encode($value) if(utf8::is_utf8($value) || !utf8::decode($copy));
	return $value;
}

# A log that cannot be written fails on every request, and each warning can send
# an email, so only the first is reported until the write works again, which the
# caller says by deleting the entry from %failing.  The object's own logger is
# used if it has one.
sub _report_failure
{
	my($self, $what, $message) = @_;

	return if($failing{$what}++);

	my $report_to = $self->{'logger'} // $logger;
	$report_to->warn($message) if($report_to);
}

# Write one access record to vwf.log (CSV format) and optionally to syslog.
# All user-influenced fields are escaped through _csv_escape before output.
# Create the log file, with its header row, if there isn't one yet.  Several
# workers can get here at once, so it is opened for appending, which cannot
# truncate another's rows, and the header is written under a lock only while the
# file is empty.  An empty file left by logrotate is given its header too.
sub _create_vwflog
{
	my ($vwflog) = @_;

	return if(-s $vwflog);

	open(my $fout, '>>', $vwflog);
	flock($fout, LOCK_EX);
	unless(-s $fout) {
		print $fout '"domain_name","time","IP","country","type","language","http_code","template","args","messages","error","duration_ms"',
			"\n";
	}
	close $fout;
}

sub _vwflog
{
	my $self = shift;

	my ($vwflog, $info, $lingua, $syslog, $message, $log, $request_start) = @_;

	# Calculate request duration in milliseconds if a start timer was supplied.
	# $request_start is a Timer::Simple, so ask it for the seconds that have
	# passed: its numeric overload yields elapsed(), so subtracting it from the
	# clock gave an epoch's worth of seconds (about 1.8e12 ms per request).  A
	# plain epoch is still accepted for callers that pass one.
	my $duration_ms = '';
	if($request_start) {
		my $seconds = ref($request_start) ? $request_start->elapsed() : Time::HiRes::time() - $request_start;
		$duration_ms = int($seconds * 1000);
	}

	# Determine which template was rendered for this request (may be empty on error).
	my $template;
	if($log) {
		$template = $log->template();
	}
	if(!defined($template)) {
		$template = '';
	}
	$message ||= '';

	# Collect any warn/notice-level messages emitted during this request.
	my $warnings;
	if(my $messages = $info->messages()) {
		# Encoded before joining: joining a character string to a UTF-8 byte
		# string would encode the bytes a second time
		$warnings = join('; ',
			map { _utf8_bytes($_) }
			grep defined, map { (($_->{'level'} eq 'warn') || ($_->{'level'} eq 'notice')) ? $_->{'message'} : undef } @{$messages}
			)
	}
	$warnings ||= '';

	my $country = $lingua->country() || 'unknown';

	# The parameters, without the CSRF token: logs are read by more people than
	# the client who was given it
	my $args = $info->as_string(raw => 1) // '';
	$args =~ s/\b(csrf_token=)[^;]*/$1\[REDACTED]/g;

	# Append the record.  autodie makes a failed open fatal, even inside an if,
	# so catch it: a full disc or wrong permissions must not crash a live request,
	# nor lose the syslog copy below.
	eval {
		_create_vwflog($vwflog);
		open(my $fout, '>>', $vwflog);
		# SECURITY - CSV injection defence:
		#   Every user-visible field is passed through _csv_escape so that
		#   embedded double-quotes cannot break the CSV column structure, and
		#   leading formula characters cannot trigger code execution when the
		#   file is opened in a spreadsheet application.
		# Each value is encoded on its own: joining them first would mix
		# character and byte strings
		print $fout map { _utf8_bytes($_) }
			'"', _csv_escape($info->domain_name()), '",',
			'"', strftime('%F %T', localtime), '",',
			'"', _csv_escape($ENV{REMOTE_ADDR} // ''), '",',
			'"', _csv_escape($country), '",',
			'"', _csv_escape($info->browser_type()), '",',
			'"', _csv_escape($lingua->language() // ''), '",',
			$info->status(), ',',
			'"', _csv_escape($template), '",',
			'"', _csv_escape($args), '",',
			'"', _csv_escape($warnings), '",',
			'"', _csv_escape($message), '",',
			$duration_ms,
			"\n";
		close($fout);
		delete $failing{'vwf.log'};
		1;
	} or $self->_report_failure('vwf.log', "Can't write to $vwflog: $@");

	# Optionally mirror the record to syslog (configured via the syslog stanza).
	if($syslog) {
		# An unreachable syslog daemon makes syslog() die: that must not
		# crash a live request either
		eval {
			local $SIG{__DIE__};

			unless(Sys::Syslog->can('openlog')) {
				require Sys::Syslog;
				Sys::Syslog->import();
			}

			# Configure the socket transport if the options say how.
			# setlogsock() dies without a type, so work one out, and leave
			# the system's default alone when there is nothing to go on
			if(ref($syslog) eq 'HASH') {
				my %socket = %{$syslog};
				$socket{'type'} //= $socket{'host'} ? 'udp' : $socket{'path'} ? 'unix' : undef;
				Sys::Syslog::setlogsock(\%socket) if($socket{'type'});
			}
			Sys::Syslog::openlog($self->{script_name}, 'cons,pid', 'user');
			my @values = (
				$info->domain_name() || '',
				$ENV{REMOTE_ADDR} || '',
				$country,
				$info->browser_type() || '',
				$lingua->language() || '',
				$info->status() || '',
				$template || '',
				$args,
				$duration_ms,
				$warnings,
				$message
			);

			# Use positional %s/%d format args so that special characters in the
			# values cannot be interpreted as syslog format directives.
			Sys::Syslog::syslog('info|local0', '%s %s %s %s %s %d %s %s %d %s %s',
				map { _utf8_bytes($_) } @values);
			Sys::Syslog::closelog();
			delete $failing{'syslog'};
			1;
		} or $self->_report_failure('syslog', "Can't write to syslog: $@");
	}
}

sub DESTROY
{
	if(defined($^V) && ($^V ge 'v5.14.0')) {
		return if ${^GLOBAL_PHASE} eq 'DESTRUCT';	# >= 5.14.0 only
	}
	my $self = shift;

	# Clean up resources before shutdown
	$logger->info('Shutting down') if(defined($logger));
	if($buffercache && !$exit_requested) {
		$buffercache->purge();
	}
	if($rate_limit_cache) {
		# Memcached can't purge().
		# I don't like this hardwired code, it would be better if I could find a way to determine if a driver can run purge()
		$rate_limit_cache->purge() if($rate_limit_cache->short_driver_name() ne 'Memcached');
	}
	if(my $info_cache = $self->{info_cache}) {
		$info_cache->purge();
	}
	if($lingua_cache) {
		$lingua_cache->purge();
	}
	CHI->stats->flush();
	Log::WarnDie->dispatcher(undef);
}

=head1 HOW TO VIEW DATA ON THE WEB TRAFFIC

Every request a site handles is one line in its access log (the C<vwflog>
setting; see L</Other settings>): the site's name, the time, the client's
address and country, the kind of client (C<web>, C<mobile>, C<search>,
C<robot>), the language, the HTTP status, the template used, the arguments, any
messages or error, and how long the request took in milliseconds.  The
C<meta_data> page shows a few counts.  To see more - who the visitors are, when
they come, which pages they read, where in the world they are, and which of them
look like people - read the log with L<Database::BI> (0.028.0 or later), a web
application that turns data files into charts, tables and maps.

The log needs no preparation.  It is an ordinary CSV file; it holds every site
on the server, one after another, so the recipe below keeps only one site's rows.

=over 4

=item 1. Install Database::BI on your own computer, not on the web server.

  cpanm Database::BI

It reads the log over SSH, so it needs a login on the server that works without
asking for a password (a key in C<ssh-agent>, say).  It never writes to the
server.

=item 2. For the map, fetch two free files of address ranges.

The log says where a client is only as a country code.  To put a visitor on a
map, DB-IP's free I<IP to City Lite> and I<IP to ASN Lite> downloads
(L<https://db-ip.com/db/lite.php>, CC BY 4.0, so credit DB-IP) turn an address
into a place.  Save them in a folder called F<dbip> in your home directory.  Leave
this step, and the C<addresses> and C<lookup> lines of the recipe, out if the map
is not wanted.

=item 3. Save the recipe below as F<bandsman.recipe>.

Change C<bandsman.com> to your site's name (the first column of the log), and
C<LOG> to the login and the place of the log on the server.  The rotated copies
that C<logrotate> makes (C<vwf.log.1.gz>, C<vwf.log.2.gz>, and so on) are read
too; Database::BI unzips each as it is read.  Delete the C<stack> lines for any the
server does not keep.

=item 4. Run it.

  database-bi
  # open http://127.0.0.1:3000/recipes, paste the recipe, click Check, then Run

or, for a cron job that keeps the page up to date,

  bi-recipe bandsman.recipe

Running it again reads the log again and brings the same page up to date, in
place.

=back

=head2 The recipe

    # What the Web::VWF access log says about bandsman.com.
    #
    # The log is read where it is, over SFTP, as the user named in LOG, and so are
    # the rotated copies (vwf.log.1.gz to vwf.log.5.gz), which are gzipped: they are
    # unzipped here as they are read.  It holds every site on the server, so each
    # card keeps only this site's rows.  If the server keeps fewer rotated logs, delete
    # the stack lines for the ones it does not.

    recipe "bandsman.com traffic"

    set SITE "bandsman.com"
    set LOG "me@bandsman.com:/var/log/bandsman.com/vwf.log"

    data file "$LOG"
    stack file "$LOG.1.gz"
    stack file "$LOG.2.gz"
    stack file "$LOG.3.gz"
    stack file "$LOG.4.gz"
    stack file "$LOG.5.gz"

    # Where each address is, from DB-IP's free city and network files (CC BY 4.0,
    # https://db-ip.com/db/lite.php), which are in ~/dbip.  The first run reads the
    # city file once (about 15 seconds); after that only new addresses are looked up.
    addresses "$TMPDIR/vwf-places.csv" from IP
        ranges "~/dbip/dbip-city-lite*.csv.gz"
            columns -, geo_country, region, city, latitude, longitude
        ranges "~/dbip/dbip-asn-lite-*.csv.gz"
            columns asn, owner
    lookup places file "$TMPDIR/vwf-places.csv" key ip column IP

    field day = substr(time, 0, 10)
    field hour_of_day = hour(time)
    # A request refused before a page was drawn (a 403) has no template, so its
    # page is read from the request's arguments (page=people) instead; "(none)"
    # is left for a request that named no page.
    field page = coalesce(rx(template, '([^/]+)\.tmpl$'), rx(args, 'page=([^;]+)'), "(none)")
    field outcome = if(http_code >= 400, "refused", "served")

    # Who is asking, for the map: a person (web or mobile, and let in), a search
    # engine (type search), or a robot or a refused request.
    field visitor = if(http_code >= 400, "robot or refused", if(type = "robot", "robot or refused", if(type = "search", "search engine", "person")))

    canvas "bandsman.com: what the log shows"
        text "bandsman.com traffic, from the Web::VWF log"
            size 20
            bold
        bar "Requests a day"
            category day
            value rows
            where domain_name is "$SITE"
            width half
        bar "Requests by hour of the day"
            category hour_of_day
            value rows
            where domain_name is "$SITE"
            width half
        pie "Who is asking (web, mobile, search engine, robot)"
            category type
            where domain_name is "$SITE"
            width third
        pie "Served or refused"
            category outcome
            where domain_name is "$SITE"
            width third
        pie "Language"
            category language
            where domain_name is "$SITE"
            width third
        bar "Busiest pages"
            category page
            value rows
            top 10
            horizontal
            where domain_name is "$SITE"
            where page is not "(none)"
            width half
        bar "Slowest pages (average milliseconds)"
            category page
            value avg of duration_ms
            top 10
            horizontal
            where domain_name is "$SITE"
            where page is not "(none)"
            width half
        map "Where the visitors are"
            latitude latitude
            longitude longitude
            colour visitor
            colour rule "person" #2e7d32
            colour rule "search engine" #1565c0
            colour rule "robot or refused" #c62828
            colour default #757575
            popup city, geo_country, visitor, type, http_code
            where domain_name is "$SITE"
            width full
            height 4
        bar "Visitors by country"
            category country
            value rows
            top 10
            where domain_name is "$SITE"
            width half
        bar "Visitors by address (the heaviest users)"
            category IP
            value rows
            top 10
            where domain_name is "$SITE"
            width half
        table "Refused or failed requests"
            columns time, IP, country, type, http_code, args, messages, error
            where domain_name is "$SITE"
            where http_code >= 400
        table "Requests that logged a message or error"
            columns time, IP, page, args, messages, error
            where domain_name is "$SITE"
            where error is not empty

=head2 What you see

One page of charts and tables:

=over 4

=item * Requests a day, and by hour of the day.

=item * Who is asking: people on a computer (C<web>) or a phone (C<mobile>),
search engines and robots; and which requests were served and which refused.

=item * The language of each request.

=item * The busiest pages, and the slowest, by average milliseconds.

=item * A map of the visitors, coloured by who they look like: green for a person
(a C<web> or C<mobile> client that was let in), blue for a search engine, red for
a robot or for any request that was refused.  Click a marker for the city, the
country and the kind of client behind it.  Many visitors in one place share a
marker.

=item * The countries and the addresses with the most requests.

=item * Two tables: the requests that were refused (status 400 or more), with the
address, country and arguments of each, and the requests that logged an error.

=back

A request counts as I<legitimate> here when its client is a C<web> or C<mobile>
one and it was let in.  The server decides the kind of client and refuses
(C<403>) what its access rules deny, so a robot that pretends to be a browser is
shown as a person.  To read it differently, change the C<visitor> line of the
recipe, which is the whole rule.  Use the I<Recipes> page's I<Check> button to
test a change without running it.

Every card is an ordinary Database::BI card, so click one to filter, sort or
export its rows.

=head1 LIMITATIONS

=over 4

=item * An error thrown while a page is being rendered gives the client an empty
C<200> response, and no line in the access log.

=item * The rate-limit and throttle counts are not updated atomically, and with
the default C<Memory> cache each worker counts on its own.

=item * The SQL-injection filter can match ordinary text such as "order by", and
then refuses that address for the life of the worker.

=item * A response served from the L<FCGI::Buffer> cache is not written to the
access log, so the C<meta_data> counts are too low.

=item * Loading this module sets C<PATH> to Unix directories (except on
Windows), and turns on
L<Carp::Always> and L<CGI::Carp>'s C<fatalsToBrowser>, which can show internal
details to a client.

=item * The C<lint_content> CGI parameter lets any client turn on HTML checking.

=item * L<CGI::Alert>, which mails the administrator when a request dies or warns,
is recommended and not required, because it cannot be installed on Windows.  It
is loaded when it is installed, except on Windows.  Without it, nothing is mailed.

=back

=head1 SEE ALSO

=over 4

=item * L<Configure an Object at Runtime|Object::Configure>

=item * L<Test Dashboard|https://nigelhorne.github.io/Web-VWF/coverage/>

=back

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=head1 LICENCE AND COPYRIGHT

Copyright 2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.

=cut

1;
