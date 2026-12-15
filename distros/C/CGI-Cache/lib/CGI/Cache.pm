package CGI::Cache;

use 5.008001;
use strict;
use warnings;

use B ();
use Cache::SizeAwareFileCache;
use File::Spec;
use Scalar::Util qw( reftype );
use Storable qw( freeze );
use Tie::Restore;

our $VERSION = '1.4401';

#-----------------------------------------------------------------------------------------------------------------------

# Global because CatchSTDOUT and CatchSTDERR need them

# The temporarily stored output
our $THE_CAPTURED_OUTPUT = '';

# References to the filehandles to send output to. These are normally STDOUT and STDERR.
our $OUTPUT_HANDLE = undef;
our $ERROR_HANDLE = undef;

# Used to determine if there was an error in the script that caused it to write to STDERR
our $WROTE_TO_STDERR = 0;

# Indicates whether output should be sent to the output filehandle when print() is called.
our $ENABLE_OUTPUT = 1;

# Global because the tests need them. They really should be lexically scoped to this package.

# The cache
our $THE_CACHE = undef;

# The cache key
our $THE_CACHE_KEY = undef;

# Path to cache. Used by the tests to clean things up.
our $CACHE_PATH = '';

# 1 indicates that we started capturing output
my $CAPTURE_STARTED = 0;

# 1 indicates that we are currently capturing output
my $CAPTURING = 0;

# Set by our warn() and die() handlers, so that a script that warned or died doesn't have its output cached
my $CALLED_WARN_OR_DIE = 0;

# The filehandles to monitor. These are normally STDOUT and STDERR.
my $WATCHED_OUTPUT_HANDLE = undef;
my $WATCHED_ERROR_HANDLE = undef;

# The objects that the watched handles were tied to before we tied them, if any. (Under mod_perl, STDOUT is tied to the
# Apache module.) Undef means that there is no old tie.
my $OLD_STDOUT_TIE = undef;
my $OLD_STDERR_TIE = undef;

# Override the CORE warn and die. Modules like CGI::Carp use CORE::GLOBAL::die instead of $SIG{__DIE__} to override the
# default die. This "use subs" handles that way of doing things. In addition, _bind() points $SIG{__DIE__} to our die
# implementation.
# NOTE: I'm not sure what will happen if someone sets CORE::GLOBAL::die *and* $SIG{__DIE__}
use subs qw( warn die );

# The original warn and die handlers
my $OLD_WARN_SIG = undef;
my $OLD_DIE_SIG = undef;

#-----------------------------------------------------------------------------------------------------------------------

sub warn
{
  $CALLED_WARN_OR_DIE = 1;

  # $OLD_WARN_SIG is defined if the previous handler was set using signals
  if ($OLD_WARN_SIG)
  {
    $OLD_WARN_SIG->(@_);
  }
  else
  {
    CORE::warn(@_);
  }
}

#-----------------------------------------------------------------------------------------------------------------------

sub die
{
  # An exception caught by an eval isn't a failure of the script
  $CALLED_WARN_OR_DIE = 1 unless $^S;

  # $OLD_DIE_SIG is defined if the previous handler was set using signals. Perl doesn't call a __DIE__ handler that is
  # already running, and neither do we: CGI::Carp's die() runs, then calls CORE::die(), which calls us.
  if ($OLD_DIE_SIG && !(ref $OLD_DIE_SIG eq 'CODE' && B::svref_2object($OLD_DIE_SIG)->DEPTH))
  {
    $OLD_DIE_SIG->(@_);
  }
  else
  {
    CORE::die(@_);
  }
}

#-----------------------------------------------------------------------------------------------------------------------

# Write the captured output to the cache if the CGI script exits before calling stop(). The output isn't cached if the
# script is exiting because of an error.
END
{
  return unless $CAPTURE_STARTED;

  # A non-zero exit status means the script failed, whether it called exit() or died
  my $failed = $CALLED_WARN_OR_DIE || $WROTE_TO_STDERR || $? != 0;

  stop($failed ? 0 : 1);
}

#-----------------------------------------------------------------------------------------------------------------------

sub setup
{
  my $options = shift;

  $options = {} unless defined $options;

  die "CGI::Cache::setup() takes a single hash reference for options"
    unless ref $options && reftype($options) eq 'HASH' && !@_;

  # Copy the options so that filling in the defaults doesn't change the caller's hashes
  $options = { %$options };
  $options->{'cache_options'} = { %{ $options->{'cache_options'} } } if defined $options->{'cache_options'};

  die "CGI::Cache::setup() takes either a cache or cache_options, not both"
    if defined $options->{'cache'} && defined $options->{'cache_options'};

  $options = _set_defaults($options);

  $THE_CACHE = $options->{'cache'};

  unless (defined $THE_CACHE)
  {
    $THE_CACHE = Cache::SizeAwareFileCache->new($options->{'cache_options'});
    die "Cache::SizeAwareFileCache::new failed\n" unless defined $THE_CACHE;
  }

  $WATCHED_OUTPUT_HANDLE = $options->{'watched_output_handle'};
  $WATCHED_ERROR_HANDLE = $options->{'watched_error_handle'};

  $OUTPUT_HANDLE = $options->{'output_handle'};
  $ERROR_HANDLE = $options->{'error_handle'};

  $ENABLE_OUTPUT = $options->{'enable_output'};

  return 1;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _set_defaults
{
  my $options = shift;

  $options->{'cache_options'} = _set_cache_defaults($options->{'cache_options'}) unless defined $options->{'cache'};

  $options->{'watched_output_handle'} = \*STDOUT unless defined $options->{'watched_output_handle'};
  $options->{'watched_error_handle'} = \*STDERR unless defined $options->{'watched_error_handle'};

  $options->{'output_handle'} = $options->{'watched_output_handle'} unless defined $options->{'output_handle'};
  $options->{'error_handle'} = $options->{'watched_error_handle'} unless defined $options->{'error_handle'};

  $options->{'enable_output'} = 1 unless defined $options->{'enable_output'};

  return $options;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _set_cache_defaults
{
  my $cache_options = shift;

  # The namespace defaults to the script's name. SCRIPT_NAME isn't defined if we are running in off-line mode.
  unless (defined $cache_options->{'namespace'})
  {
    my $script = defined $ENV{'SCRIPT_NAME'} ? $ENV{'SCRIPT_NAME'} : $0;

    (undef, undef, $cache_options->{'namespace'}) = File::Spec->splitpath($script, 0);
  }

  $cache_options->{'default_expires_in'} = $Cache::Cache::EXPIRES_NEVER
    unless defined $cache_options->{'default_expires_in'};

  $cache_options->{'cache_root'} = _compute_default_cache_root() unless defined $cache_options->{'cache_root'};

  $cache_options->{'max_size'} = $Cache::SizeAwareFileCache::NO_MAX_SIZE unless defined $cache_options->{'max_size'};

  return $cache_options;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _compute_default_cache_root
{
  $CACHE_PATH = File::Spec->catfile(File::Spec->tmpdir(), 'CGI_Cache');

  return $CACHE_PATH;
}

#-----------------------------------------------------------------------------------------------------------------------

sub set_key
{
  my $key = \@_;

  # Sort hash keys, so that equal hashes freeze to the same key
  local $Storable::canonical = 1;

  $THE_CACHE_KEY = freeze $key;

  return 1;
}

#-----------------------------------------------------------------------------------------------------------------------

sub start
{
  die "Cache key must be defined before calling CGI::Cache::start()" unless defined $THE_CACHE_KEY;

  # First see if a cached file already exists
  my $cached_output = $THE_CACHE->get($THE_CACHE_KEY);

  if (defined $cached_output)
  {
    print $OUTPUT_HANDLE $cached_output;
    return 0;
  }

  _bind();

  $CAPTURE_STARTED = 1;

  return 1;
}

#-----------------------------------------------------------------------------------------------------------------------

sub stop
{
  return 0 unless $CAPTURE_STARTED;

  my $cache_output = shift;
  $cache_output = 1 unless defined $cache_output;

  _unbind();

  $THE_CACHE->set($THE_CACHE_KEY, $THE_CAPTURED_OUTPUT) if $cache_output;

  # Reset the state for the next request in persistent environments like mod_perl
  $CAPTURE_STARTED = 0;
  $THE_CAPTURED_OUTPUT = '';
  $WROTE_TO_STDERR = 0;
  $CALLED_WARN_OR_DIE = 0;
  $THE_CACHE_KEY = undef;

  return 1;
}

#-----------------------------------------------------------------------------------------------------------------------

sub pause
{
  # Nothing happens if capturing was not started, or you are not currently capturing
  return 0 unless $CAPTURE_STARTED && $CAPTURING;

  _unbind('output');

  return 1;
}

#-----------------------------------------------------------------------------------------------------------------------

sub continue
{
  # Nothing happens unless capturing was started and you are currently not capturing
  return 0 unless $CAPTURE_STARTED && !$CAPTURING;

  _bind('output');

  return 1;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _bind
{
  my @handles = @_;

  @handles = ('output', 'error') unless @handles;

  # The tie objects are still referenced while output is being captured, which is expected here
  no warnings 'untie';

  if (grep { $_ eq 'output' } @handles)
  {
    $OLD_STDOUT_TIE = tied *$WATCHED_OUTPUT_HANDLE;

    tie *$WATCHED_OUTPUT_HANDLE, 'CGI::Cache::CatchSTDOUT';

    $CAPTURING = 1;
  }

  return unless grep { $_ eq 'error' } @handles;

  $OLD_STDERR_TIE = tied *$WATCHED_ERROR_HANDLE;

  # Monitor STDERR to see if the script has any problems
  tie *$WATCHED_ERROR_HANDLE, 'CGI::Cache::MonitorSTDERR';

  # Store the previous warn() and die() handlers, unless they are ours. (We don't want to call ourselves if the user
  # calls setup twice!)
  if (defined $main::SIG{'__WARN__'} && $main::SIG{'__WARN__'} ne \&warn)
  {
    $OLD_WARN_SIG = $main::SIG{'__WARN__'} if $main::SIG{'__WARN__'} ne '';
    $main::SIG{'__WARN__'} = \&warn;
  }

  if (defined $main::SIG{'__DIE__'} && $main::SIG{'__DIE__'} ne \&die)
  {
    $OLD_DIE_SIG = $main::SIG{'__DIE__'} if $main::SIG{'__DIE__'} ne '';
    $main::SIG{'__DIE__'} = \&die;
  }

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _unbind
{
  my @handles = @_;

  @handles = ('output', 'error') unless @handles;

  # The tie objects are still referenced while output is being captured, which is expected here
  no warnings 'untie';

  if (grep { $_ eq 'output' } @handles)
  {
    untie *$WATCHED_OUTPUT_HANDLE;
    tie *$WATCHED_OUTPUT_HANDLE, 'Tie::Restore', $OLD_STDOUT_TIE;

    $CAPTURING = 0;
  }

  return unless grep { $_ eq 'error' } @handles;

  untie *$WATCHED_ERROR_HANDLE;
  tie *$WATCHED_ERROR_HANDLE, 'Tie::Restore', $OLD_STDERR_TIE;

  $main::SIG{'__DIE__'} = $OLD_DIE_SIG if defined $OLD_DIE_SIG;
  undef $OLD_DIE_SIG;

  $main::SIG{'__WARN__'} = $OLD_WARN_SIG if defined $OLD_WARN_SIG;
  undef $OLD_WARN_SIG;

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Runs $code with the watched 'output' or 'error' handle untied, so that the tie classes can use the real handle without
# calling themselves, and returns its result.
sub _untied
{
  my ($which, $code) = @_;

  _unbind($which);

  my $result = $code->();

  _bind($which);

  return $result;
}

#-----------------------------------------------------------------------------------------------------------------------

sub invalidate_cache_entry
{
  $THE_CACHE->remove($THE_CACHE_KEY);

  return 1;
}

#-----------------------------------------------------------------------------------------------------------------------

sub clear_cache
{
  $THE_CACHE->clear();

  return 1;
}

#-----------------------------------------------------------------------------------------------------------------------

sub buffer
{
  $THE_CAPTURED_OUTPUT = join('', @_) if @_;

  return $THE_CAPTURED_OUTPUT;
}

#-----------------------------------------------------------------------------------------------------------------------

# Ties the watched output handle, capturing everything printed to it
package CGI::Cache::CatchSTDOUT;

#-----------------------------------------------------------------------------------------------------------------------

sub TIEHANDLE
{
  my $package = shift;

  return bless {}, $package;
}

#-----------------------------------------------------------------------------------------------------------------------

sub PRINT
{
  my $self = shift;

  # print() adds $, and $\ to its output, but they aren't in our arguments
  my $text = join(defined $, ? $, : '', @_) . (defined $\ ? $\ : '');

  return $self->_write($text);
}

#-----------------------------------------------------------------------------------------------------------------------

sub PRINTF
{
  my $self = shift;
  my $format = shift;

  return $self->_write(sprintf($format, @_));
}

#-----------------------------------------------------------------------------------------------------------------------

sub WRITE
{
  my ($self, $buffer, $length, $offset) = @_;

  $offset = 0 unless defined $offset;
  my $text = defined $length ? substr($buffer, $offset, $length) : substr($buffer, $offset);

  $self->_write($text);

  return length $text;
}

#-----------------------------------------------------------------------------------------------------------------------

sub BINMODE
{
  my ($self, $layer) = @_;

  return $self->_with_handle(sub { defined $layer ? binmode($_[0], $layer) : binmode($_[0]) });
}

#-----------------------------------------------------------------------------------------------------------------------

sub FILENO
{
  my $self = shift;

  return $self->_with_handle(sub { fileno $_[0] });
}

#-----------------------------------------------------------------------------------------------------------------------

sub _write
{
  my ($self, $text) = @_;

  $CGI::Cache::THE_CAPTURED_OUTPUT .= $text;

  return 1 unless $CGI::Cache::ENABLE_OUTPUT;

  return $self->_print($text);
}

#-----------------------------------------------------------------------------------------------------------------------

# Prints $text, which already ends with any $\
sub _print
{
  my ($self, $text) = @_;

  local $\;

  return $self->_with_handle(sub { print { $_[0] } $text });
}

#-----------------------------------------------------------------------------------------------------------------------

# Calls $code with the output handle, while the watched handle is untied
sub _with_handle
{
  my ($self, $code) = @_;

  return CGI::Cache::_untied('output', sub { $code->($CGI::Cache::OUTPUT_HANDLE) });
}

#-----------------------------------------------------------------------------------------------------------------------

# Ties the watched error handle, to detect whether the script wrote to it
package CGI::Cache::MonitorSTDERR;

our @ISA = ('CGI::Cache::CatchSTDOUT');

#-----------------------------------------------------------------------------------------------------------------------

sub _write
{
  my ($self, $text) = @_;

  $CGI::Cache::WROTE_TO_STDERR = 1;

  return $self->_print($text);
}

#-----------------------------------------------------------------------------------------------------------------------

# Calls $code with the error handle, while the watched handle is untied
sub _with_handle
{
  my ($self, $code) = @_;

  return CGI::Cache::_untied('error', sub { $code->($CGI::Cache::ERROR_HANDLE) });
}

#-----------------------------------------------------------------------------------------------------------------------

1;

=head1 NAME

CGI::Cache - Perl extension to help cache output of time-intensive CGI scripts

=head1 SYNOPSIS

Here's a simple example:

  #!/usr/bin/perl

  use CGI;
  use CGI::Cache;

  # Set up cache
  CGI::Cache::setup();

  my $cgi = CGI->new;

  CGI::Cache::set_key($cgi->Vars);

  # This should short-circuit the rest of the loop if a cache value is
  # already there
  CGI::Cache::start() or exit;

  print $cgi->header, "\n";

  print <<EOF;
  <html><body>
  <p>
  This prints to STDOUT, which will be cached.
  The next visit with the same parameters will be served
  the cached STDOUT instead of executing this 'print'.
  </body></html>
  EOF

Here's a more complex example:

  use CGI;
  use CGI::Cache;

  my $query = CGI->new;

  # Set up a cache in /tmp/CGI_Cache/demo_cgi, with publicly
  # unreadable cache entries, a maximum size of 20 megabytes,
  # and a time-to-live of 6 hours.
  CGI::Cache::setup( { cache_options =>
                       { cache_root => '/tmp/CGI_Cache',
                         namespace => 'demo_cgi',
                         directory_umask => 077,
                         max_size => 20 * 1024 * 1024,
                         default_expires_in => '6 hours',
                       }
                     } );

  CGI::Cache::set_key( $query->Vars );
  CGI::Cache::invalidate_cache_entry()
    if $query->param( 'force_regenerate' ) eq 'true';
  CGI::Cache::start() or exit;

  print "Content-type: text/html\n\n";

  print <<EOF;
  <html><body>
  <p>
  This prints to STDOUT, which will be cached.
  If the next visit is within 6 hours, the cached STDOUT
  will be served instead of executing these 'prints'.
  </p>
  EOF

  CGI::Cache::pause();

  print <<EOF;
  <p>This is not cached.</p>
  EOF

  CGI::Cache::continue();

  print <<EOF;
  </body></html>
  EOF

  # Optional unless you're using a persistent environment such as FastCGI
  CGI::Cache::stop();

=head1 DESCRIPTION

This module is intended to be used in a CGI script that may
benefit from caching its output. Some CGI scripts may take
longer to execute because the data needed in order to construct
the page may not be quickly computed. Such a script may need to
query a remote database, or may rely on data that doesn't arrive
in a timely fashion, or it may just be computationally intensive.
Nonetheless, if you can afford the tradeoff of showing older,
cached data vs. CGI execution time, then this module will perform
that function.

This module was written such that any existing CGI code could benefit
from caching without really changing any of existing CGI code guts.
The CGI script can do just what it has always done, that is, construct
an html page and print it to the output file descriptor, then exit.
What you'll do in order to cache pages is include the module, specify
some cache options and the cache key, and then call start() to begin
caching output.

Internally, the CGI::Cache module ties the output file descriptor (usually
STDOUT) to an internal variable to which all output is saved. When the user
calls stop() (or the END{} block of CGI::Cache is executed during script
shutdown) the contents of the variable are inserted into the cache using the
cache key the user specified earlier with set_key().

Once a page has been cached in this fashion, a subsequent visit to that page
will invoke the start() function again, which will then check for an existing
cache entry for the given key before continuing through the code. If the cache
entry exists, then the cache entry's content is printed to the output
filehandle (usually STDOUT) and a 0 is returned to indicate that cached output
was used.

=head2 CHOOSING A CACHE KEY

The cache key is used by CGI::Cache to determine when cached
output can be used. The key should be a unique data structure
that fully describes the execution of the script. Conveniently,
CGI::Cache can take the CGI module's parameters (using
CGI::Vars) as the key. However, in some cases you may want to
specially construct the key.

For example, say we have a CGI script "airport" that computes the
number of miles between major airports. You supply two airport codes
to the script and it builds a web page that reports the number of
miles by air between those two locations. In addition, there is a
third parameter which tells the script whether to write debugging
information to a log file. Suppose the URL for Indianapolis Int'l to
Chicago O'Hare looked like:

  http://www.some.machine/cgi/airport?from=IND&to=ORD&debug=1

We might want to remove the debug parameter because the output from
the user's perspective is the same regardless of whether a log file is
written:

  my $params = $query->Vars;
  delete $params->{'debug'};
  CGI::Cache::set_key( $params );
  CGI::Cache::start() or exit;

=head2 THE CGI::CACHE ROUTINES

=over 4

=item setup(...)

  setup( { [cache_options => \%cache_options | cache => $cache],
            [enable_output => 1],
            [watched_output_handle => \*STDOUT],
            [watched_error_handle => \*STDERR],
            [output_handle => <watched_output_handle>],
            [error_handle => <watched_error_handle>] } );

  <enable_output> - used to disable output while caching
  <cache_options> - options for configuration of the cache
  <cache> - a cache object to use instead, such as one from CHI
  <watched_output_handle> - the file handle to monitor for normal output
  <watched_error_handle> - the file handle to monitor for error output
  <output_handle> - the file handle to which to send normal output
  <error_handle> - the file handle to which to send error output

Sets up the module. The I<cache_options> parameter contains the same values as
the parameters for the Cache::SizeAwareFileCache module's new() method, with
the same defaults. Below is a brief overview of the options and their
defaults. This overview may be out of date with your version of
Cache::SizeAwareFileCache. Consult I<perldoc Cache::SizeAwareFileCache> for
more accurate information.

=over 4

=item $cache_options{cache_root}

The cache_root is the file system location of the cache.  Leaving this unset
will cause the cache to be created in a subdirectory of your temporary
directory called CGI_Cache.

=item $cache_options{namespace}

Namespaces provide isolation between cache objects. It is recommended
that you use a namespace that is unique to your script. That way you
can have multiple scripts whose output is cached by CGI::Cache, and
they will not collide. This value defaults to a subdirectory of your
temp directory whose name matches the name of your script (as reported
by $ENV{SCRIPT_NAME}, or $0 if $ENV{SCRIPT_NAME} is not defined).

=item $cache_options{default_expires_in}

If the "default_expires_in" option is set, all objects in this cache will be
cleared after that number of seconds. If this option is not provided, the
cache entry will never expire by default.

=item $cache_options{max_size}

"max_size" specifies the maximum size of the cache, in bytes.  Cache objects
are removed during the set() operation in order to reduce the cache size
before the new cache value is added. The default size is unlimited.

=back

Instead of I<cache_options>, you can pass a ready-made I<cache>: any object with
get(), set(), remove() and clear() methods that work like CHI's and
Cache::Cache's. With L<CHI>, for example, the output can be cached in
memcached, Redis or a database:

  use CHI;

  CGI::Cache::setup( { cache => CHI->new( driver => 'File',
                                          root_dir => '/tmp/CGI_Cache',
                                          namespace => 'demo_cgi',
                                          expires_in => '6 hours' ) } );

CGI::Cache uses Cache::Cache by default, even though it is no longer
maintained, because it loads much faster than CHI. A plain CGI script loads
its modules on every request, so this cost matters most there. Serving a
cached page from a plain CGI script took about 50 ms with Cache::Cache and
about 130 ms with CHI's File driver (CHI loads more than twice as many
modules). Under FastCGI or mod_perl, the script loads CHI only once, and
after that CHI is the faster of the two: serving a cached page took about
0.2 ms with CHI and about 1 ms with Cache::Cache. So if your script runs
under FastCGI or mod_perl, pass a CHI object as I<cache>, as in the example
above.

Normally CGI::Cache monitors STDOUT, storing output in a temporary buffer,
before printing it to the output filehandle. It also monitors STDERR in order
to determine if your CGI script has failed: if it has failed, then the buffer
is discarded. Otherwise, the buffered output is cached for a later execution
of your program.

The enable_output option allows you to cache the output but not
send it to the output filehandle. This is useful, for example, if you want to
store the output, then use buffer() to access it for processing before calling
stop(), which stores the buffer in the cache.

The remaining four optional parameters allow you to modify the filehandles
that CGI::Cache listens on and outputs to. The watched handles are the handles
which CGI::Cache will monitor for output. The output and error handles are the
handles to which CGI::Cache will send the output after it is cached. These
default to whatever the watched handles are. This feature is useful when
CGI::Cache is used to cache output to files:

  use CGI::Cache;

  open FH, ">TEST.OUT";

  CGI::Cache::setup( { watched_output_handle => \*FH } );
  CGI::Cache::set_key( 'test key' );
  CGI::Cache::start() or exit;

  # This is cached, and then sent to FH
  print FH "Test output 1\n";

  CGI::Cache::stop();

  close FH;

NOTE: If you plan to modify warn() or die() (i.e. redefine $SIG{__WARN__} or
$SIG{__DIE__}) so that they no longer print to STDERR, you must do so before
calling setup(). For example, if you do a "require CGI::Carp
qw(fatalsToBrowser)", make sure you do it before calling CGI::Cache::setup().


=item set_key ( <data> );

set_key takes any type of data (e.g. a list, a string, a reference to
a complex data structure, etc.) and uses it to create a unique key to
use when caching the script's output.


=item start();

Could you guess that the start() routine is what does all the work? It is this
call that actually looks for an existing cache file and prints the output if
it exists. If the cache file does not exist, then CGI::Cache captures the
output filehandle and redirects the CGI script's output to the cache file.

This function returns 1 if caching has started, and 0 if the cached output was
printed. A common metaphor for using this function is:

  CGI::Cache::start() or exit;

This function dies if you haven't yet defined your cache key.


=item $status = stop( [<cache_output>] );

    <cache_output> - do we write the captured output to a cache file?

The stop() routine tells us to stop capturing output.  The argument
"cache_output" tells us whether or not to store the captured output in
the cache. By default this argument is 1, since this is usually what
we want to do. In an error condition, however, we may not want to
cache the output.  A cache_output argument of 0 is used in this case.

You don't have to call the stop() routine if you simply want to catch
all output that the script generates for the duration of its
execution.  If the script exits without calling stop(), CGI::Cache
will call it for you upon program exit. CGI::Cache will B<not> cache
the output if your script dies, writes to STDERR, or exits with a non-zero
status. To exit successfully without caching, call stop(0) first.

This function returns 0 if capturing has not been started (by a call
to start()), and 1 otherwise.

=item $status = pause();

Temporarily disable caching of output. Returns 0 if CGI::Cache
is not currently caching output, and 1 otherwise.


=item $status = continue();

Re-enable caching of output.  This function returns 0 if capturing has
not been started (by a call to start()) or if pause() was not
previously called, and 1 otherwise.


=item $scalar = buffer( [<content>] );

The buffer method gives direct access to the buffer of cached output. The
optional <content> parameter allows you to set the contents using a list or
scalar. (The list will be joined into a scalar and stored in the buffer.) The
return value is the contents of the buffer after any changes.


=item $status = invalidate_cache_entry();

Forces the cache entry to be invalidated. It is always successful, and always
returns 1. It doesn't make much sense to call this after calling start(), as
CGI::Cache will have already determined that the cache entry is invalid.


=item $status = clear_cache();

Deletes the cache. It is always successful, and always returns 1.

=back


=head1 CGI::Cache and Persistent Environments

CGI::Cache supports persistent environments. The key is the return value from
start()---if the return value is 0, then cached output has been printed, and
your persistent script should not regenerate its output. Typically you would
do something like:

  our $COUNTER;

  while(NEW CONNECTION)
  {
    CGI::Cache::set_key(...);

    $COUNTER++;

    CGI::Cache::start() or next;

    ... NORMAL OUTPUT ...
    print $COUNTER;

    CGI::Cache::stop();
  }

When you invoke a CGI script like this using a URL like
http://www.some.machine/cgi-bin/scriptname.fcgi the output will report that
the counter is 1. If you reload this web page, you will get cached
information--even though the counter was incremented, the reloaded web page
will say that the counter is 1.

However, if you change the parameters to the request by visiting
http://www.some.machine/cgi-bin/scriptname.fcgi?var=1 (assuming your cache key
is based on the parameters) you will get an updated web page.  The counter
will show the correct value based on the number of times you reloaded the web
page.  For example, if you did 2 reloads, the counter should be reported as
4---the first load, plus two reloads, plus the final load with changed
parameters.

Finally, if you revisit http://www.some.machine/cgi-bin/scriptname.fcgi, you
will see the cached web page with the counter equal to 1.

The next few subsections provide examples of how to use CGI::Cache with
different persistent CGI environments.

=head2 CGI::Fast

Here's an example with CGI::Fast:

  #!/usr/bin/perl

  use strict;

  use CGI::Fast;
  use CGI::Cache;

  my $COUNTER = 0;

  # Set up cache
  CGI::Cache::setup();

  while (my $cgi = CGI::Fast->new)
  {
    CGI::Cache::set_key($cgi->Vars);

    $COUNTER++;

    # This should short-circuit the rest of the loop if a cache value is
    # already there
    CGI::Cache::start() or next;

    print $cgi->header, "\n";

    print<<EOF;
  <html>
  <head><title>FastCGI</title></head>
  <body>Counter: $COUNTER PID: $$</body>
  </html>
  EOF

    CGI::Cache::stop();
  }

=head2 FCGI

Here's an example with FCGI:

  #!/usr/bin/perl

  use strict;

  use FCGI;
  use CGI::Cache;
  use CGI;
  use IO::Handle;

  my $COUNTER = 0;

  my $stdout = IO::Handle->new;
  my $stderr = IO::Handle->new;

  my %env;

  my $request = FCGI::Request(\*STDIN, $stdout, $stderr, \%env);

  # Set up cache
  if ($request->IsFastCGI())
  {
    CGI::Cache::setup( { output_handle => $stdout,
                         error_handle => $stderr } );
  }
  else
  {
    CGI::Cache::setup();
  }

  while ($request->Accept() >= 0)
  {
    my $cgi = CGI->new($env{QUERY_STRING});
    CGI::Cache::set_key($cgi->Vars);

    $COUNTER++;

    # This should short-circuit the rest of the loop if a cache value is
    # already there
    CGI::Cache::start() or next;

    print $cgi->header, "\n";

    print<<EOF;
  <html>
  <head><title>FastCGI</title></head>
  <body>Counter: $COUNTER PID: $$</body>
  </html>
  EOF

    CGI::Cache::stop();
  }


=head1 ALTERNATIVES

CGI::Cache's niche is an existing CGI script: it caches the script's output
without changes to how the script prints it. New code has better options:

=over 4

=item * Caching in a reverse proxy or the web server

Send a C<Cache-Control> header and let Varnish, nginx (C<proxy_cache> or
C<fastcgi_cache>) or Apache's C<mod_cache> serve repeat requests without
running the script at all. This is the fastest option, and needs no Perl
module.

=item * L<Plack::Middleware::Cached>

For applications written for PSGI/Plack (including those built on Dancer2,
Mojolicious or Catalyst), this middleware caches whole responses, keyed on the
request, in any CHI-like cache. L<CGI::Emulate::PSGI> can run an old CGI
script under Plack.

=item * L<CHI>

The maintained successor to Cache::Cache, with drivers for files, memory,
memcached, Redis and databases. Its C<compute()> method caches the result of a
block of code, which suits code that builds a page in a string rather than
printing it. CGI::Cache can also store its output in a CHI cache: see the
I<cache> option of setup().

=back

=head1 BUGS

No known bugs.

Please report bugs and suggestions at
L<https://github.com/coppit/cgi-cache/issues>.

=head1 LICENSE

This code is distributed under the GNU General Public License (GPL) Version 2.
See the file LICENSE in the distribution for details.

=head1 AUTHOR

The original code (written before October 1, 2000) was written by Broc
Seib, and is copyright (c) 1998 Broc Seib.

The CGI::Cache namespace was donated by Terrance Brannon, who kindly allowed
the current codebase to replace his.

Maintenance of CGI::Cache is now being done by David Coppit
E<lt>david@coppit.orgE<gt>.

=head1 SEE ALSO

L<Cache::SizeAwareFileCache>, L<CHI>

=cut
