use v5.36;

package Work;

# The functions the tests' workers run, by name, as a worker is a new
# perl, which loads this module.

use Time::HiRes qw(sleep time);
use Ekorn::Pipeline;
use Ekorn::Pipeline::Context qw(result_number result_original);
use Ekorn::Pipeline::Stop;

our $VERSION = 'v0.0.1';


sub times_ten ($x) { return $x * 10 }

sub same ($x) { return $x }

sub nap ($x) { sleep 0.1; return $x }

sub odd_dropped_even_twice ($x) { return $x % 2 ? () : ($x, $x) }

sub jittery ($x) { sleep rand 0.03; return $x * 10 }

sub slow_first ($x) { sleep($x == 1 ? 0.5 : 0.02); return $x }

sub bad_at_five ($x) { die "bad $x\n" if $x == 5; return $x }

sub nap_bad_at_five ($x) { sleep 0.2; die "bad $x\n" if $x == 5; return $x }

sub stop_at_four ($x) { return $x == 4 ? Stop('last') : $x }

sub exits_at_two ($x) { CORE::exit(3) if $x == 2; return $x }

# What a worker was started with: its command line's arguments after
# the -e code, and whether its token is still in its environment.
sub started_with ($x) {
    return {
        argv         => [@ARGV],
        token_in_env => exists $ENV{EKORN_PIPELINE_WORKERS_TOKEN} ? 1 : 0,
    };
}

# Errors that are objects: a hash, an object of a class both sides
# load, and one holding a handle, which Storable can't freeze.
sub dies_with_hash ($x) { die {code => 42, value => $x} }

sub dies_with_object ($x) { die Work::Error->new("no $x") }


sub dies_with_handle ($x) {
    die bless {message => "a handle for $x", fh => \*STDIN}, 'Work::Error';
}


sub gives_code ($x) {
    return sub { 1 }
}

sub whose ($x) { return "$x from $$" }

sub ending_q ($x) { return [$x, Ekorn::Pipeline::ending() ? 1 : 0] }

# Where its value stands in the run, as the block sees it.
sub where ($x) {
    return [$x, Ekorn::Pipeline::run_context(), result_original(), result_number()];
}


# Logs the value to $log.PID, then naps.
sub logged ($x, $log) {
    open my $fh, '>>', "$log.$$" or die $!;
    say { $fh } $x;
    close $fh;
    sleep 0.05;
    return $x;
}


sub log_init ($log, $greeting) {
    open my $fh, '>>', "$log.$$" or die $!;
    say { $fh } "init $$";
    close $fh;
    return ($greeting, $log);
}


sub greet ($x, $greeting, $log) { return "$greeting $x" }


sub log_done ($greeting, $log) {
    open my $fh, '>>', "$log.$$" or die $!;
    say { $fh } "done $$";
    close $fh;
    return;
}


sub no_database (@) { die "no database\n" }


# A key's lookup, for once_per: logs the key, naps, gives its "geo".
sub geo ($key, $log) {
    open my $fh, '>>', "$log.$$" or die $!;
    say { $fh } $key;
    close $fh;
    sleep 0.2;
    return "geo:$key";
}


sub log_path ($log) { return $log }


# A run of in_workers inside the block: the stage nested in itself.
sub nested ($x) {
    require Ekorn::Pipeline::Workers;
    return [
        Ekorn::Pipeline->new(Ekorn::Pipeline::Workers::in_workers(
            2, 'Work::times_ten',))->($x .. $x + 2)];
}


# For once_per: a key's lookup, logged to $log.PID, slow for PC1.
sub slow_pc1 ($key, $log) {
    open my $fh, '>>', "$log.$$" or die $!;
    say { $fh } $key;
    close $fh;
    sleep($key eq 'PC1' ? 0.5 : 0.02);
    return "geo:$key";
}


# For once_per: a key's lookup, logged, that takes a while.
sub slow_lookup ($key, $log) {
    open my $fh, '>>', "$log.$$" or die $!;
    say { $fh } $key;
    close $fh;
    sleep 0.3;
    return "geo:$key";
}

# Logs the key, and when its 0.3 s lookup started and ended, to $log.PID.
sub timed_lookup ($key, $log) {
    my $started = time;
    sleep 0.3;
    my $ended = time;
    open my $fh, '>>', "$log.$$" or die $!;
    say { $fh } "$key $started $ended";
    close $fh;
    return "geo:$key";
}

sub no_key_3 ($x) { die "no key $x\n" if $x == 3; return $x }

sub slow_or_quick ($key) { sleep($key eq 'slow' ? 0.3 : 0); return $key }

sub hundredfold ($x) { return $x * 100 }

# Value 4 stops at once; 1 to 3 finish 0.2 s apart, so a flush takes
# them one at a time, before the stop's turn comes.
sub staggered_stop ($x) {
    Stop('stop') if $x == 4;
    sleep 0.2 * $x - 0.1;
    return $x;
}


# A stop that isn't an array, which carries nothing.
sub hash_stop_at_two ($x) {
    die bless {}, 'Ekorn::Pipeline::Stop' if $x == 2;    ## no critic (ErrorHandling::RequireCarping): a stop, as Ekorn takes one
    return $x;
}


# A lookup that runs a once_per of its own: the stage nested in itself.
sub nested_once_per ($k) {
    require Ekorn::Pipeline::Workers;
    my $inner = Ekorn::Pipeline->new(
        Ekorn::Pipeline::Workers::once_per(sub { $_ % 2 }, 2, 'Work::hundredfold'));
    return [$inner->($k, $k + 1)];
}


package Work::Error {
    use overload '""' => sub ($self, @) { "Work::Error: $self->{message}" },
        fallback      => 1;


    sub new ($class, $message) { return bless {message => $message}, $class }


    sub message ($self) { return $self->{message} }
}

1;
