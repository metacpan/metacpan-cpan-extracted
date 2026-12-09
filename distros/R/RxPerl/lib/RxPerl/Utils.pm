package RxPerl::Utils;
use strict;
use warnings;

use Exporter 'import';
our @EXPORT_OK = qw/
    immortalize decapitate
    get_timer_subs get_interval_subs
    call_safely
/;

our $VERSION = "v6.31.0";

my %KEEP_ALIVE;

sub immortalize {
    my ($var) = @_;

    $KEEP_ALIVE{$var} = $var;
}

sub decapitate {
    my ($var) = @_;

    delete $KEEP_ALIVE{$var};
}

sub get_timer_subs {
    my $package = ((caller(1))[3] =~ /^(.+)\:\:/)[0];
    my ($fn1, $fn2) = map "${package}::$_", '_timer', '_cancel_timer';
    no strict 'refs';
    return map \&{ $_ }, $fn1, $fn2;
}

sub get_interval_subs {
    my $package = ((caller(1))[3] =~ /^(.+)\:\:/)[0];
    my ($fn1, $fn2) = map "${package}::$_", '_interval', '_cancel_interval';
    no strict 'refs';
    return map \&{ $_ }, $fn1, $fn2;
}

# Calls a user-provided sub. If it dies, the exception is sent to the subscriber
# as an error notification and an empty list is returned; otherwise returns
# (1, $result). Meant to be used like this:
#
#     my ($ok, $result) = call_safely($subscriber, $fn, @args) or return;
sub call_safely {
    my ($subscriber, $fn, @args) = @_;

    my $result;
    my $ok = eval { $result = $fn->(@args); 1 };

    return (1, $result) if $ok;

    my $err = $@; # copying because Perl passes args by alias, and $@ can be overwritten by op_tap
    $subscriber->{error}->($err) if defined $subscriber->{error};

    return;
}

1;
