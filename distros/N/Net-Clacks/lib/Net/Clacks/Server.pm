package Net::Clacks::Server;
#---AUTOPRAGMASTART---
use v5.36;
use strict;
use diagnostics;
use mro 'c3';
use English qw(-no_match_vars);
use Carp qw[carp croak confess cluck longmess shortmess];
our $VERSION = 39;
use autodie qw( close );
use Array::Contains;
use utf8;
use Encode qw(is_utf8 encode_utf8 decode_utf8);
use Data::Dumper;
use builtin qw[true false is_bool];
no warnings qw(experimental::builtin); ## no critic (TestingAndDebugging::ProhibitNoWarnings)
#---AUTOPRAGMAEND---

use XML::Simple;
use Time::HiRes qw(sleep usleep time clock_gettime CLOCK_MONOTONIC);
use Sys::Hostname;
use Errno;
use IO::Socket::IP;
use IO::Select;
use IO::Socket::SSL;
use YAML::Syck;
use MIME::Base64;
use File::Copy;
use Scalar::Util qw(looks_like_number weaken);

# For turning off SSL session cache
use Readonly;
Readonly my $SSL_SESS_CACHE_OFF => 0x0000;

# Version of the server-to-server (interclacks) protocol. Both ends of a link must
# speak the same one, otherwise the link is refused. Client protocol is not affected.
Readonly my $INTERCLACKS_PROTOCOL => 2;

# Smallest difference between two cache entry versions (seconds)
Readonly my $VERSION_STEP => 0.000001;

my %overheadflags = (
    A => "auth_token", # Authentication token
    O => "auth_ok", # Authentication OK
    F => "auth_failed", # Authentication FAILED

    E => 'error_message', # Server to client error message

    C => "close_all_connections",
    D => "discard_message",
    G => "forward_message",
    I => "set_interclacks_mode", # value: "protocolversion serverid" or 0, disables 'G' and 'U'
    L => "lock_for_sync", # value: true/false, only available in interclacks client mode
    M => "informal_message", # informal message, no further operation on it
    N => "no_logging",
    S => "shutdown_service", # value: positive number (number in seconds before shutdown). If interclacks clients are present, should be high
                             # enough to flush all buffers to them

    U => "return_to_sender",
    Z => "no_flags", # Only sent when no other flags are set
);

BEGIN {
    {
        # We need to add some extra function to IO::Socket::SSL so we can track the client ID
        # on both TCP and Unix Domain Sockets
        no strict 'refs'; ## no critic (TestingAndDebugging::ProhibitNoStrict)
        *{"IO::Socket::SSL::_setClientID"} = sub {
            my ($self, $cid) = @_;
    
            ${*$self}{'__client_id'} = $cid; ## no critic (References::ProhibitDoubleSigils)
            return;
        };
        
        *{"IO::Socket::SSL::_getClientID"} = sub {
            my ($self) = @_;
    
            return ${*$self}{'__client_id'} || ''; ## no critic (References::ProhibitDoubleSigils)
        };

    }
    
}

sub new($class, $isDebugging, $configfile) {

    my $self = bless {}, $class;

    $self->{isDebugging} = $isDebugging;
    $self->{configfile} = $configfile;

    $self->{timeoffset} = 0;

    if(defined($ENV{CLACKS_SIMULATED_TIME_OFFSET})) {
        $self->{timeoffset} = 0 + $ENV{CLACKS_SIMULATED_TIME_OFFSET};
        print "****** RUNNING WITH A SIMULATED TIME OFFSET OF ", $self->{timeoffset}, " seconds ******\n";
    }

    $self->{cache} = {};

    return $self;
}

sub init($self) {
    # Dummy function for backward compatibility
    carp("Deprecated call to init(), you can remove that function from your code");
    return;
}

sub run($self) {
    if(!defined($self->{initHasRun}) || !$self->{initHasRun}) {
        $self->_init();
    }

    my $nextdebugfile = 0;

    while($self->{keepRunning}) {
        my $now = time;

        if($now > $nextdebugfile) {
            $nextdebugfile = $now + 10;
            $self->_saveDebugFile();
        }

        # Check for shutdown time
        if($self->{shutdowntime} && $self->{shutdowntime} < $now) {
            print STDERR "Shutdown time has arrived!\n";
            $self->{keepRunning} = 0;
        }

        $self->runOnce();

        # The throttle is applied as the select() timeout inside
        # _clientInput(), NOT as a sleep here. Same knobs, same units, same
        # idle CPU - but the wait is cancelled the instant a client sends
        # something or a new one connects, which a sleep can never be. See
        # the note at the select() call.
        if($self->{workCount}) {
            $self->{usleep} = 0;
        } elsif($self->{usleep} < $self->{config}->{throttle}->{maxsleep}) {
            $self->{usleep} += $self->{config}->{throttle}->{step};
        }
    }

    $self->runShutdown();

    return;
}

sub runOnce($self) {
    if(!defined($self->{initHasRun}) || !$self->{initHasRun}) {
        $self->_init();
    }

    $self->{workCount} = 0;

    $self->_handleClockJump();

    my $now = $self->_getTime();
    if($self->{savecache} && $now > ($self->{lastsavecache} + $self->{persistanceinterval})) {
        $self->{lastsavecache} = $now;
        $self->_savePersistanceFile();
        $self->{savecache} = 0;
    }

    # We are in client mode. We need to add an interclacks link
    if(defined($self->{config}->{master}->{socket}) || defined($self->{config}->{master}->{ip})) {
        $self->_addInterclacksLink();
    }

    $self->_addNewClients();

    $self->_disconnectClients();

    if(!(scalar keys %{$self->{clients}})) {
        # Nobody connected, so there is no client input phase to run - but
        # this used to be a flat sleep(0.1), which meant an idle server sat
        # awake doing nothing ten times a second and STILL made the first
        # connection of the day wait up to a tenth of a second. Wait on the
        # listeners instead: the accept in the next pass then happens the
        # moment somebody knocks, and a quiet server costs one wakeup per
        # timeout rather than ten per second.
        my $idle = $self->{usleep} / 1000; # usleep is in milliseconds
        $idle = 0.5 if($idle < 0.5);
        $self->{selector}->can_read($idle);
        return $self->{workCount};
    }

    $self->_clientInput();


    foreach my $cid (keys %{$self->{clients}}) {
        while(@{$self->{clients}->{$cid}->{charbuffer}}) {
            my $buf = shift @{$self->{clients}->{$cid}->{charbuffer}};

            $self->{workCount}++;
            if($buf eq "\r") {
                next;
            } elsif($buf eq "\n") {
                next if($self->{clients}->{$cid}->{buffer} eq ''); # Empty lines

                my %inmsg = (
                    message => $self->{clients}->{$cid}->{buffer},
                    releasetime => $now + $self->{clients}->{$cid}->{inmessagedelay},
                );
                push @{$self->{clients}->{$cid}->{inmessages}}, \%inmsg;
                $self->{clients}->{$cid}->{buffer} = '';
            } else {
                $self->{clients}->{$cid}->{buffer} .= $buf;
            }
        }

        if($self->{interclackslock} && !$self->{clients}->{$cid}->{interclacksclient}) {
            # We are locked into interclacks sync lock, but this is not the connection to master,
            # so we don't handle the input buffer for this client at the moment.
            next;
        }


        while(scalar @{$self->{clients}->{$cid}->{inmessages}}) {
            last if($self->{clients}->{$cid}->{inmessages}->[0]->{releasetime} > $now);
            my $inmsgtmp = shift @{$self->{clients}->{$cid}->{inmessages}};
            my $inmsg = $inmsgtmp->{message};

            # Handle CLACKS identification header
            if($inmsg =~ /^CLACKS\ (.+)/) {
                $self->{clients}->{$cid}->{clientinfo} = $1;
                $self->{clients}->{$cid}->{clientinfo} =~ s/\;/\_/g;
                print "Client at ", $cid, " identified as ", $self->{clients}->{$cid}->{clientinfo}, "\n";
                next;
            }

            $self->{nodebug} = 0;
            $self->{sendinterclacks} = 1;
            $self->{interclacksmessage} = $inmsg; # Cache commands replace this with their versioned form
            $self->{discardafterlogging} = 0;
            # Handle OVERHEAD messages before logging (for handling 'N' flag correctly)
            $self->_handleMessageOverhead($cid, $inmsg);

            # Ignore other command when not authenticated
            if(!$self->{clients}->{$cid}->{authok}) {
                next;
            }

            if(!$self->{nodebug}) {
                # Add ALL incoming messages as debug-type messages to the outbox
                my %tmp = (
                    sender => $cid,
                    type => 'DEBUG',
                    data => $inmsg,
                );

                push @{$self->{outbox}}, \%tmp;
            }

            if($self->{discardafterlogging}) {
                next;
            }



            if($inmsg =~ /^OVERHEAD\ /) {
                # Already handled
                next;
            } elsif($self->_handleMessageDirect($cid, $inmsg)) {
                # Fallthrough
            } elsif($self->_handleMessageCaching($cid, $inmsg)) {
                # Fallthrough
            } elsif($self->_handleMessageControl($cid, $inmsg)) {
                # Fallthrough
            # local managment commands
            } else {
                print STDERR "ERROR Unknown_command ", $inmsg, "\r\n";
                $self->{sendinterclacks} = 0;
                $self->{clients}->{$cid}->{outbuffer} .= "OVERHEAD E unknown_command " . $inmsg . "\r\n";
            }

            # forward interclacks messages
            if($self->{sendinterclacks}) {
                $self->_sendToInterclacks($self->{interclacksmessage}, $cid);
            }

        }

    }

    # Clean up algorithm, only run every so often
    if($self->{nextcachecleanup} < $now) {
        $self->_cacheCleanup();
        $self->{nextcachecleanup} = $now + $self->{config}->{cachecleaninterval};

    }

    $self->_outboxToClientBuffer();
    $self->_clientOutput();

    return $self->{workCount};
}

sub runShutdown($self) {
    print "Shutting down...\n";

    # Make sure we save the latest version of the persistance file
    $self->_savePersistanceFile();

    sleep(0.5);
    foreach my $cid (keys %{$self->{clients}}) {
        print "Removing client $cid\n";
        # Try to notify the client (may or may not work);
        $self->_evalsyswrite($self->{clients}->{$cid}->{socket}, "\r\nQUIT\r\n");

        # Remove from the selector AND explicitly close — relying on Perl GC was
        # leaving handles (and thus OS file descriptors) alive whenever IO::Select
        # still held a reference, particularly for IO::Socket::SSL handles.
        eval { ## no critic (ErrorHandling::RequireCheckingReturnValueOfEval)
            $self->{selector}->remove($self->{clients}->{$cid}->{socket});
        };
        $self->_safeCloseSocket($self->{clients}->{$cid}->{socket});
        delete $self->{clients}->{$cid};
    }
    print "All clients removed\n";

    # Close the listening sockets too so the next process can re-bind without
    # waiting for the kernel to release the port / unix-socket inode.
    foreach my $listener (@{$self->{tcpsockets}}) {
        $self->_safeCloseSocket($listener);
    }
    $self->{tcpsockets} = [];

    return;
}

sub _saveDebugFile($self) {
    if(defined($self->{config}->{debugfile})) {
        if(open(my $ofh, '>', $self->{config}->{debugfile})) {
            print $ofh Dumper($self->{clients});
            close $ofh;
        }
    }
    return;
}

sub _savePersistanceFile($self) {
    if(!$self->{persistance}) {
        return;
    }

    print "Saving persistance file\n";

    my $tempfname = $self->{config}->{persistancefile} . '_';
    my $backfname = $self->{config}->{persistancefile} . '_bck';
    if($self->{savecache} == 1) {
        # Normal savecache operation only
        copy($self->{config}->{persistancefile}, $backfname);
    }

    my $persistancedata = chr(0) . 'CLACKSV4' . Dump({cache => $self->{cache}, clearversion => $self->{clearversion}}) . chr(0) . 'CLACKSV4';
    $self->_writeBinFile($tempfname, $persistancedata);
    move($tempfname, $self->{config}->{persistancefile});

    if($self->{savecache} == 2) {
        # Need to make sure we have a valid backup file, since we had a general problem while loading
        copy($self->{config}->{persistancefile}, $backfname);
    }

    return;
}

sub _evalsyswrite($self, $socket, $buffer) {
    return false unless(length($buffer));

    my $written = 0;
    my $ok = 0;
    eval { ## no critic (ErrorHandling::RequireCheckingReturnValueOfEval)
        $written = syswrite($socket, $buffer);
        $ok = 1;
    };
    if($EVAL_ERROR || !$ok) {
        print STDERR "Write error: $EVAL_ERROR\n";
        return -1;
    }

    return $written;
}

sub _getTime($self) {
    my $now = time + $self->{timeoffset};

    return $now;
}

# All our timers use wall clock time. If somebody steps the clock, shift every running
# timer by the same amount. Otherwise a step backwards would stop pings and interclacks
# reconnects until the clock has caught up again, and a step forward would time out
# every single client.
sub _handleClockJump($self) {
    my $offset = time - clock_gettime(CLOCK_MONOTONIC);
    if(!defined($self->{clockoffset})) {
        $self->{clockoffset} = $offset;
        return;
    }

    my $jump = $offset - $self->{clockoffset};
    $self->{clockoffset} = $offset;
    # Small adjustments (NTP slewing) are harmless
    return if(abs($jump) < 0.5);

    print STDERR "System clock jumped by $jump seconds, adjusting timers\n";

    foreach my $timer (qw[nextinterclackscheck nextcachecleanup lastsavecache shutdowntime]) {
        $self->{$timer} += $jump if($self->{$timer});
    }
    foreach my $cid (keys %{$self->{clients}}) {
        my $client = $self->{clients}->{$cid};
        # Zero means "disabled" or "not running" for some of these
        foreach my $timer (qw[lastping lastinterclacksping lastmessage authtimeout failtime writefailtime]) {
            $client->{$timer} += $jump if($client->{$timer});
        }
        foreach my $message (@{$client->{inmessages}}, @{$client->{outmessages}}) {
            $message->{releasetime} += $jump;
        }
    }

    return;
}

# ---- Versioned cache entries ----
#
# Every write to the cache gets a version (timestamp + server ID) from the server that
# FIRST receives it. This version is never changed afterwards. All servers on the network
# only accept a write if its version is higher than what they already have, so all of them
# end up with the same value, no matter in which order the messages arrive.

# Remember the highest version timestamp we have seen
sub _seenVersion($self, $timestamp) {
    if($timestamp > $self->{highestversion}) {
        $self->{highestversion} = $timestamp;
    }
    return;
}

# Timestamp for a new write. Always higher than anything we have seen so far, even if
# our own clock is running behind the clocks of other servers.
sub _newVersion($self) {
    my $timestamp = $self->_getTime();
    if($timestamp < $self->{highestversion} + $VERSION_STEP) {
        $timestamp = $self->{highestversion} + $VERSION_STEP;
    }
    $timestamp = sprintf('%.6f', $timestamp);
    $self->{highestversion} = $timestamp;

    return $timestamp;
}

# Compare version of a message to a cache entry (or clearversion): -1 older, 0 same, 1 newer
sub _compareVersion($self, $timestamp, $serverid, $entry) {
    return $timestamp <=> $entry->{cachetime} || $serverid cmp $entry->{serverid};
}

# mode: U = value, D = deleted, S = value from SETANDSTORE
sub _keyversionMessage($self, $ckey, $mode = '') {
    my $entry = $self->{cache}->{$ckey};
    if($mode eq '') {
        $mode = $entry->{deleted} ? 'D' : 'U';
    }

    # Send the age instead of a timestamp, so it doesn't matter if the clocks differ
    my $age = $self->_getTime() - $entry->{accesstime};
    $age = 0 if($age < 0);

    return 'KEYVERSION ' . $entry->{cachetime} . ' ' . $entry->{serverid} . ' ' . sprintf('%.3f', $age) . ' ' . $mode . ' ' . $ckey . '=' . $entry->{data};
}

# Write from one of our own clients
sub _localWrite($self, $ckey, $value, $deleted = 0) {
    my $now = $self->_getTime();
    $self->{cache}->{$ckey} = {
        data => $value,
        cachetime => $self->_newVersion(),
        serverid => $self->{serverid},
        accesstime => $now,
        announced => $now,
        deleted => $deleted,
    };
    $self->{savecache} = 1;
    return;
}

# INCREMENT and DECREMENT are forwarded as operation, not as value. This way, no counts
# get lost if multiple servers count on the same key at the same time.
sub _localCount($self, $ckey, $step) {
    my $timestamp = $self->_newVersion();
    $self->_applyCount($ckey, $step, $timestamp, $self->{serverid});
    $self->{interclacksmessage} = 'KEYVERSION ' . $timestamp . ' ' . $self->{serverid} . ' 0 I ' . $ckey . '=' . $step;
    return;
}

# Returns true if the operation was applied
sub _applyCount($self, $ckey, $step, $timestamp, $serverid) {
    my $now = $self->_getTime();
    my $entry = $self->{cache}->{$ckey};
    my $oldval = 0;

    if(defined($entry)) {
        my $isnewer = $self->_compareVersion($timestamp, $serverid, $entry) > 0;
        if($entry->{deleted}) {
            return false if(!$isnewer);
        } else {
            $oldval = $entry->{data} if(looks_like_number($entry->{data}));
            if(!$isnewer) {
                # Still counts, but the entry keeps the higher version
                ($timestamp, $serverid) = ($entry->{cachetime}, $entry->{serverid});
            }
        }
    }

    $self->{cache}->{$ckey} = {
        data => $oldval + $step,
        cachetime => $timestamp,
        serverid => $serverid,
        accesstime => $now,
        announced => $now,
        deleted => 0,
    };
    $self->{savecache} = 1;

    return true;
}

# Versioned write from another server
sub _handleKeyversion($self, $cid, $timestamp, $serverid, $age, $mode, $ckey, $cval) {
    $self->{sendinterclacks} = 0;
    if(!looks_like_number($timestamp) || !looks_like_number($age)) {
        print STDERR "Invalid KEYVERSION from $cid for key $ckey\n";
        return;
    }

    my $now = $self->_getTime();
    $self->_seenVersion($timestamp);

    # Written before the last CLEARCACHE?
    if(defined($self->{clearversion}) && $self->_compareVersion($timestamp, $serverid, $self->{clearversion}) <= 0) {
        return;
    }

    if($mode eq 'I') {
        $self->{sendinterclacks} = 1 if(looks_like_number($cval) && $self->_applyCount($ckey, $cval, $timestamp, $serverid));
        return;
    }

    my $accesstime = $now - $age;
    my $deleted = $mode eq 'D' ? 1 : 0;
    my $entry = $self->{cache}->{$ckey};

    if(defined($entry) && $self->_compareVersion($timestamp, $serverid, $entry) <= 0) {
        # We already have this or something newer. But the key might have been in use
        # on the other server more recently than here.
        if(!$deleted && !$entry->{deleted} && $accesstime > $entry->{accesstime}) {
            $entry->{accesstime} = $accesstime;
            $self->{savecache} = 1;
            $self->_announceAccess($ckey, $cid);
        }
        return;
    }

    if(!$deleted && defined($entry) && !$entry->{deleted} && $entry->{accesstime} > $accesstime) {
        $accesstime = $entry->{accesstime};
    }
    $self->{cache}->{$ckey} = {
        data => $deleted ? '' : $cval,
        cachetime => $timestamp,
        serverid => $serverid,
        accesstime => $accesstime,
        announced => $accesstime,
        deleted => $deleted,
    };
    $self->{savecache} = 1;
    $self->{sendinterclacks} = 1;

    if($mode eq 'S') {
        # Only the winning write gets here, so listeners end up with the same value as the cache
        push @{$self->{outbox}}, {
            sender => $cid,
            type => 'SETANDSTORE',
            name => $ckey,
            value => $cval,
        };
    }

    return;
}

# Tell the other servers every now and then that a key is still in use. Otherwise, a key
# that is only read on one server would go stale and disappear on all others.
sub _announceAccess($self, $ckey, $excludecid) {
    my $entry = $self->{cache}->{$ckey};
    if($entry->{accesstime} - $entry->{announced} < $self->{config}->{stalecachetime} / 10) {
        return;
    }
    $entry->{announced} = $entry->{accesstime};
    $self->_sendToInterclacks($self->_keyversionMessage($ckey), $excludecid);

    return;
}

# Forget everything that was written before CLEARCACHE was called
sub _clearCache($self, $timestamp, $serverid) {
    $self->{clearversion} = {
        cachetime => $timestamp,
        serverid => $serverid,
    };
    foreach my $ckey (keys %{$self->{cache}}) {
        if($self->_compareVersion($timestamp, $serverid, $self->{cache}->{$ckey}) >= 0) {
            delete $self->{cache}->{$ckey};
        }
    }
    $self->{savecache} = 1;
    $self->{interclacksmessage} = 'CLEARVERSION ' . $timestamp . ' ' . $serverid;

    return;
}

sub _sendToInterclacks($self, $message, $excludecid) {
    foreach my $cid (keys %{$self->{clients}}) {
        next if($cid eq $excludecid || !$self->{clients}->{$cid}->{interclacks});
        $self->{clients}->{$cid}->{outbuffer} .= $message . "\r\n";
    }
    return;
}

# Send our complete cache to another server
sub _sendFullSync($self, $cid) {
    if(defined($self->{clearversion})) {
        $self->{clients}->{$cid}->{outbuffer} .= 'CLEARVERSION ' . $self->{clearversion}->{cachetime} . ' ' . $self->{clearversion}->{serverid} . "\r\n";
    }
    foreach my $ckey (sort keys %{$self->{cache}}) {
        $self->{clients}->{$cid}->{outbuffer} .= $self->_keyversionMessage($ckey) . "\r\n";
    }
    return;
}

# Check the "protocolversion serverid" value sent by the other server. Returns true if we
# can talk to it. If not, tell the other side why and disconnect.
sub _checkInterclacksPeer($self, $cid, $value) {
    my ($protocol, $peerid) = split/\ /, $value, 2;

    my $error;
    if(!defined($peerid) || $peerid eq '' || $protocol ne $INTERCLACKS_PROTOCOL) {
        $error = 'interclacks_version_mismatch (need interclacks protocol ' . $INTERCLACKS_PROTOCOL . ', please upgrade all servers)';
    } elsif($peerid eq $self->{serverid}) {
        $error = 'interclacks_duplicate_serverid (both servers are called ' . $peerid . ', change hostname or appname)';
    }

    if(defined($error)) {
        print STDERR "Refusing interclacks link with $cid: $error\n";
        $self->{clients}->{$cid}->{interclacks} = 0;
        $self->{clients}->{$cid}->{outbuffer} .= 'OVERHEAD E ' . $error . "\r\n";
        push @{$self->{toremove}}, $cid;
        return false;
    }

    $self->{clients}->{$cid}->{peerid} = $peerid;
    print "Interclacks link with server $peerid\n";
    return true;
}

# Drive the TLS handshake of a connection without ever blocking the main loop. A peer that
# connects but never finishes its handshake gets removed by the authentication timeout.
sub _continueHandshake($self, $cid) {
    my $client = $self->{clients}->{$cid};
    my $ok = 0;
    eval { ## no critic (ErrorHandling::RequireCheckingReturnValueOfEval)
        $ok = $client->{interclacksclient} ? $client->{socket}->connect_SSL : $client->{socket}->accept_SSL;
    };
    if($ok) {
        $client->{sslpending} = 0;
        $client->{sslwantwrite} = 0;
        $self->{workCount}++;
        return;
    }

    if($SSL_ERROR == SSL_WANT_READ || $SSL_ERROR == SSL_WANT_WRITE) {
        $client->{sslwantwrite} = $SSL_ERROR == SSL_WANT_WRITE ? 1 : 0;
        return;
    }

    print STDERR "startSSL failed for $cid: ", $SSL_ERROR, "\n";
    push @{$self->{toremove}}, $cid;

    return;
}

# Returns a process-monotonic serial number used to make client CIDs unique.
sub _nextClientSerial($self) {
    $self->{clientSerial}++;
    return $self->{clientSerial};
}

# Best-effort socket close that never throws. SSL sockets get SSL_no_shutdown so
# we don't block trying to send a TLS close_notify to a peer that's already gone.
sub _safeCloseSocket($self, $socket) {
    return if(!defined($socket));
    eval { ## no critic (ErrorHandling::RequireCheckingReturnValueOfEval)
        if(ref($socket) =~ /^IO::Socket::SSL/) {
            $socket->close(SSL_no_shutdown => 1, SSL_fast_shutdown => 1);
        } else {
            $socket->close;
        }
    };
    return;
}

sub _slurpBinFile($self, $fname) {
    # Read in file in binary mode, slurping it into a single scalar.
    # We have to make sure we use binmode *and* turn on the line termination variable completly
    # to work around the multiple idiosynchrasies of Perl on Windows
    open(my $fh, "<", $fname) or croak($ERRNO);
    local $INPUT_RECORD_SEPARATOR = undef;
    binmode($fh);
    my $data = <$fh>;
    close($fh);

    return $data;
}

sub _writeBinFile($self, $fname, $data) {
    # Write file in binmode
    # We have to make sure we use binmode *and* turn on the line termination variable completly
    # to work around the multiple idiosynchrasies of Perl on Windows
    open(my $fh, ">", $fname) or croak($ERRNO);
    local $INPUT_RECORD_SEPARATOR = undef;
    binmode($fh);
    print $fh $data;
    close($fh);

    return true;
}

sub _restorePersistanceFile($self) {
    my $previousfname = $self->{config}->{persistancefile} . '_bck';
    my $tempfname = $self->{config}->{persistancefile} . '_';
    my $loadok = 0;
    if(-f $self->{config}->{persistancefile}) {
        print "Trying to load persistance file ", $self->{config}->{persistancefile}, "\n";
        $loadok = $self->_loadPersistanceFile($self->{config}->{persistancefile});
    }

    if(!$loadok && -f $previousfname) {
        print "Trying to load backup (previous) persistance file ", $previousfname, "\n";
        $loadok = $self->_loadPersistanceFile($previousfname);
        if($loadok) {
            $self->{savecache} = 2; # Force saving a new persistance file plus a new backup
        }
    }
    if(!$loadok && -f $tempfname) {
        print "Oh no. As a final, desperate solution, trying to load a 'temporary file while saving' persistance file ", $tempfname, "\n";
        $loadok = $self->_loadPersistanceFile($tempfname);
        if($loadok) {
            $self->{savecache} = 2; # Force saving a new persistance file plus a new backup
        }
    }

    if(!$loadok) {
        print "Sorry, no valid persistance file found. Starting server 'blankety-blank'\n";
        $self->{savecache} = 2;
    } else {
        print "Persistance file loaded\n";
    }
    
    return;
}

sub _init($self) {
    if(defined($self->{initHasRun}) && $self->{initHasRun}) {
        # NOT ALLOWED!
        croak("Multiple calls to _init() are not allowed!");
    }

    my @paths;
    if(defined($ENV{'PC_CONFIG_PATHS'})) {
        push @paths, split/\:/, $ENV{'PC_CONFIG_PATHS'};
        print "Found config paths:\n", Dumper(\@paths), " \n";
    } else {
        print("PC_CONFIG_PATHS undefined, falling back to legacy mode\n");
        @paths = ('', 'configs/');
    }

    my $filedata;
    my $fname = $self->{configfile};
    foreach my $path (@paths) {
        if($path ne '' && $path !~ /\/$/) {
            $path .= '/';
        }
        my $fullfname = $path . $fname;
        next unless (-f $fullfname);
        print "   Loading config file $fullfname\n";

        $filedata = $self->_slurpBinFile($fullfname);

        foreach my $varname (keys %ENV) {
            next unless $varname =~ /^PC\_/;

            my $newval = $ENV{$varname};
            $filedata =~ s/$varname/$newval/g;
        }

        last;
    }

    if(!defined($filedata) || $filedata eq "") {
        croak("Can't load config file: Not found or empty!");
    }

    print "------- Parsing config file $fname ------\n";
    my $config = XMLin($filedata, ForceArray => [ 'ip', 'socket', 'user', 'item' ]);

    my $hname = hostname;

    # Copy hostname-specific stuff to root if it exists
    if(defined($config->{hosts}->{$hname})) {
        foreach my $key (keys %{$config->{hosts}->{$hname}}) {
            $config->{$key} = $config->{hosts}->{$hname}->{$key};
        }
    }

    $self->{config} = $config;

    # Unique name of this server on the interclacks network: hostname plus application name
    my $appname = $config->{appname};
    if(!defined($appname) || ref $appname || $appname eq '') {
        $appname = $self->{configfile};
    }
    $self->{serverid} = lc($hname) . ':' . lc($appname);
    $self->{serverid} =~ s/[^a-z0-9\:\.\-]+/_/g;
    print "Server ID is ", $self->{serverid}, "\n";

    if(!defined($self->{config}->{throttle}->{maxsleep})) {
        $self->{config}->{throttle}->{maxsleep} = 100;
    }
    if(!defined($self->{config}->{throttle}->{step})) {
        $self->{config}->{throttle}->{step} = 10;
    }

    $self->{usleep} = 0;

    if(defined($config->{ip})) {
        # SSL only needed for TCP. Unix domain sockets are unencrypted
        if(!defined($self->{config}->{ssl}) ||
                !defined($self->{config}->{ssl}->{cert}) ||
                !defined($self->{config}->{ssl}->{key})) {
            croak("Missing or incomplete SSL config!");
        }
        if(!-f $self->{config}->{ssl}->{cert}) {
            croak("SSL cert file " . $self->{config}->{ssl}->{cert} . " not found!");
        }
        if(!-f $self->{config}->{ssl}->{key}) {
            croak("SSL key file " . $self->{config}->{ssl}->{key} . " not found!");
        }
    }

    if(!defined($self->{config}->{username})) {
        croak("Username not defined!");
    }
    if(!defined($self->{config}->{password})) {
        croak("Password not defined!");
    }
    $self->{authtoken} = encode_base64($self->{config}->{username}, '') . ':' . encode_base64($self->{config}->{password}, '');

    # Add authtoken to the list of authorized users, giving it full permissions
    $self->{userlist} = {};
    $self->{userlist}->{$self->{authtoken}} = {
        read => 1,
        write => 1,
        manage => 1,
        interclacks => 1,
    };

    # Configure additional users. They can NOT be used for interclacks connections, only the default user can
    if(defined($self->{config}->{user})) {
        foreach my $user (@{$self->{config}->{user}}) {
            if(!defined($user->{username}) || !defined($user->{password})) {
                croak("User config is missing username/password");
            }
            my $authtoken = encode_base64($user->{username}, '') . ':' . encode_base64($user->{password}, '');
            $self->{userlist}->{$authtoken} = {
                read => 0,
                write => 0,
                manage => 0,
                interclacks => 0,
            };
            foreach my $key (qw[read write manage]) {
                if(defined($user->{$key}) && $user->{$key}) {
                    $self->{userlist}->{$authtoken}->{$key} = 1;
                }
            }
        }
    }

    if(defined($self->{config}->{persistancefile})) {
        $self->{persistance} = 1;
    } else {
        $self->{persistance} = 0;
    }

    if(!defined($self->{config}->{persistanceinterval})) {
        $self->{persistanceinterval} = 10;
    } else {
        $self->{persistanceinterval} = $self->{config}->{persistanceinterval};
    }

    if(!defined($self->{config}->{interclacksreconnecttimeout})) {
        $self->{config}->{interclacksreconnecttimeout} = 30;
    }

    if(!defined($self->{config}->{authtimeout})) {
        $self->{config}->{authtimeout} = 15;
    }

    # Sensible safety-net defaults so that a config which omits these still
    # disconnects hung peers instead of leaking FDs forever. Operators should
    # still set explicit values in their config; these only protect against
    # accidental omission.
    if(!defined($self->{config}->{pingtimeout})) {
        $self->{config}->{pingtimeout} = 180;
    }
    if(!defined($self->{config}->{interclackspingtimeout})) {
        $self->{config}->{interclackspingtimeout} = 60;
    }

    if(!defined($self->{config}->{deletedcachetime})) {
        $self->{config}->{deletedcachetime} = 60 * 60 * 24 * 2; # 2 days
    }
    if(!defined($self->{config}->{stalecachetime})) {
        $self->{config}->{stalecachetime} = 60 * 60 * 24; # 1 day
    }
    if($self->{config}->{deletedcachetime} <= $self->{config}->{stalecachetime}) {
        # We have to remember deletions longer than other servers keep an unused copy of the
        # key. Otherwise, deleted keys come back to life after an interclacks link was down.
        $self->{config}->{deletedcachetime} = $self->{config}->{stalecachetime} * 2;
        print STDERR "deletedcachetime must be longer than stalecachetime, using ", $self->{config}->{deletedcachetime}, " seconds\n";
    }

    if(!defined($self->{config}->{cachecleaninterval})) {
        $self->{config}->{cachecleaninterval} = 60; # 1 minute
    }

    if(!defined($self->{config}->{readfailtimeout})) {
        $self->{config}->{readfailtimeout} = 30; # 30 seconds - matches pingtimeout default
    }

    if(!defined($self->{config}->{interclacksreadfailtimeout})) {
        $self->{config}->{interclacksreadfailtimeout} = 60; # 60 seconds for interclacks (higher latency)
    }

    # Stalled-write detection: how long we'll keep a client around when we have
    # data we want to send to them but every syswrite() returns EAGAIN (or 0
    # bytes) — i.e., the kernel's send buffer is full and the peer isn't
    # draining it. Distinct from readfailtimeout (which catches "selector says
    # readable but no data") and pingtimeout (which the client can disable via
    # NOPING). This one cannot be disabled by NOPING because it doesn't depend
    # on the client sending us anything; it triggers when we cannot deliver
    # data we already have queued.
    if(!defined($self->{config}->{stalledwritetimeout})) {
        $self->{config}->{stalledwritetimeout} = 60;
    }
    if(!defined($self->{config}->{interclacksstalledwritetimeout})) {
        $self->{config}->{interclacksstalledwritetimeout} = 120; # interclacks links may have higher latency
    }

    # Init run() variables
    $self->{savecache} = 0;
    $self->{lastsavecache} = 0;
    $self->{outbox} = [];
    $self->{toremove} = [];
    $self->{clients} = {};
    $self->{shutdowntime} = 0;
    $self->{selector} = IO::Select->new();
    $self->{interclackslock} = 0;
    $self->{nextinterclackscheck} = 0;
    $self->{highestversion} = 0;
    $self->{clearversion} = undef;
    $self->{keepRunning} = 1;
    $self->{nextcachecleanup} = 0;
    $self->{initHasRun} = 1;
    # Process-monotonic serial used to make every accepted client's CID unique,
    # even when the kernel reuses ephemeral ports or many connections arrive in
    # the same wall-clock second.
    $self->{clientSerial} = 0;

    my @tcpsockets;

    if(defined($config->{ip})) {
        if(!defined($config->{port})) {
            croak("At least one IP defined, but no TCP port!");
        }
        foreach my $ip (@{$config->{ip}}) {
            my $tcp = IO::Socket::IP->new(
                LocalHost => $ip,
                LocalPort => $config->{port},
                Listen => 128, # Larger backlog so a burst of connects doesn't get rejected before the accept-drain loop runs
                Blocking => 0,
                ReuseAddr => 1,
                Proto => 'tcp',
            ) or croak($ERRNO);
            #binmode($tcp, ':bytes');
            push @tcpsockets, $tcp;
            print "Listening on $ip:", $config->{port}, "/tcp\n";
        }
    }

    if(defined($config->{socket}) || defined($self->{config}->{master}->{socket})) {
        my $udsloaded = 0;
        eval { ## no critic (ErrorHandling::RequireCheckingReturnValueOfEval)
            require IO::Socket::UNIX;
            $udsloaded = 1;
        };
        if(!$udsloaded) {
            croak("Specified a unix domain socket, but i couldn't load IO::Socket::UNIX!");
        }

        # Add the ClientID stuff to Unix domain sockets as well. We don't do this in the BEGIN{} block
        # since we are not yet sure we are going to load IO::Socket::UNIX in the first place
        {
            no strict 'refs'; ## no critic (TestingAndDebugging::ProhibitNoStrict)
            *{"IO::Socket::UNIX::_setClientID"} = sub {
                my ($self, $cid) = @_;
        
                ${*$self}{'__client_id'} = $cid; ## no critic (References::ProhibitDoubleSigils)
                return;
            };
            
            *{"IO::Socket::UNIX::_getClientID"} = sub {
                my ($self) = @_;
        
                return ${*$self}{'__client_id'} || ''; ## no critic (References::ProhibitDoubleSigils)
            };
        }
    }

    if(defined($config->{socket})) {
        foreach my $socket (@{$config->{socket}}) {
            if(-S $socket) {
                print "Removing old unix domain socket file $socket\n";
                unlink $socket;
            }
            my $tcp = IO::Socket::UNIX->new(
                Type => SOCK_STREAM(),
                Local => $socket,
                Listen => 128, # Larger backlog so a burst of connects doesn't get rejected before the accept-drain loop runs
                #Blocking => 0,
            ) or croak($ERRNO);
            $tcp->blocking(0);
            #binmode($tcp, ':bytes');
            push @tcpsockets, $tcp;
            print "Listening on Unix domain socket $socket\n";

            if(defined($config->{socketchmod}) && $config->{socketchmod} ne '') {
                my $cmd = 'chmod ' . $config->{socketchmod} . ' ' . $socket;
                print $cmd, "\n";
                `$cmd`;
            }

            if(defined($config->{socketcommands})) {
                foreach my $cmd (@{$config->{socketcommands}->{item}}) {
                    print "Running Socket command: $cmd\n";
                    `$cmd`;
                }
            }
        }
    }

    $self->{tcpsockets} = \@tcpsockets;

    #
    # THE LISTENERS GO INTO THE SELECTOR TOO.
    #
    # Not so that select() accepts for us - _addNewClients() still drains each
    # listen queue itself - but so that an incoming CONNECTION is something
    # select() can wake up on. Without them in here, select() only ever waited
    # on already-connected clients, a brand new connection was found purely by
    # polling accept() once per pass, and the loop therefore could not afford
    # to wait for long. That is what the throttle sleep in run() was paying
    # for, and it made every existing client wait too.
    #
    # With them in here the wait is cancellable by anything that matters, so
    # run() can let the idle timeout grow without costing anybody latency.
    #
    # Keyed by the stringified ref, which is unique per socket. NOT
    # contains(): it only accepts scalars and dies on a reference.
    $self->{listenerlookup} = {};
    foreach my $listener (@tcpsockets) {
        $self->{selector}->add($listener);
        $self->{listenerlookup}->{$listener} = 1;
    }

    # Need to ignore SIGPIPE, this can screw us over in certain circumstances
    # while writing to the network. We can only detect certain types of disconnects
    # after writing to the socket, but we will get a SIGPIPE if we try. So we just
    # ignore the signal and carry on as usual...
    $SIG{PIPE} = 'IGNORE';


    # Weaken the captured $self so the signal handlers don't keep the server hash
    # alive for the rest of the process. Without weakening, the closures stored in
    # %SIG hold a strong reference to $self, which prevents GC of the top-level
    # container even after the caller drops its reference. Inner contents (clients,
    # sockets, cache) are unaffected either way; this only matters when a process
    # creates/discards multiple Server instances (e.g. a supervised reload).
    my $weakself = $self;
    weaken($weakself);
    $SIG{INT}  = sub { $weakself->{keepRunning} = 0 if(defined($weakself)); };
    $SIG{TERM} = sub { $weakself->{keepRunning} = 0 if(defined($weakself)); };

    # Restore persistance file if required
    if($self->{persistance}) {
        $self->_restorePersistanceFile();
    }

    print "Ready.\n";


    return;
}

sub _loadPersistanceFile($self, $fname) {
    my $alreadyupgraded = 0;

retry:
    if(!-f $fname) {
        # Does not exist
        carp("$fname not found");
        return false;
    }

    my $data = $self->_slurpBinFile($fname);
    if(length($data) < 11) {
        carp("$fname too small");
        # Invalid file
        return false;
    }
    # V3 only has the cache itself, V4 adds the version of the last CLEARCACHE
    my $header = substr($data, 0, 9);
    if($header ne chr(0) . 'CLACKSV3' && $header ne chr(0) . 'CLACKSV4') {
        if($alreadyupgraded) {
            carp("Upgrade resulted in invalog file (wrong prefix)");
            # Something went wrong with inplace upgrade
            return;
        }
        $alreadyupgraded = 1;
        if(!$self->_inplaceUpgrade($fname)) {
            carp("Inplace upgrade failed");
            # Could not upgrade
            return false;
        }
        goto retry;
    }

    if(length($data) < 18) {
        carp("Incomplete persistance file " . $fname . " (too small)!");
        return false;
    }

    substr($data, 0, 9, ''); # Remove header

    if(substr($data, -9, 9) ne $header) {
        # Missing end bytes
        carp("Incomplete persistance file " . $fname . " (missing end bytes)!");
        return false; # Fail
    }
    substr($data, -9, 9, ''); # Remove end bytes

    $self->{cache} = {};
    $self->{clearversion} = undef;
    if(length($data)) {
        my $loaded;
        eval { ## no critic (ErrorHandling::RequireCheckingReturnValueOfEval)
            $loaded = Load($data);
        };
        if(ref $loaded ne 'HASH') {
            carp("Invalid persistance file " . $fname . "!");
            return false; # Fail
        }
        if($header eq chr(0) . 'CLACKSV4') {
            if(ref $loaded->{cache} ne 'HASH') {
                carp("Invalid persistance file " . $fname . " (no cache data)!");
                return false; # Fail
            }
            $self->{cache} = $loaded->{cache};
            $self->{clearversion} = $loaded->{clearversion};
        } else {
            $self->{cache} = $loaded;
        }
    }

    $self->_normalizeCache();

    return true;
}

# Make sure every cache entry has all required fields. Entries written by older
# versions have no server ID, their cachetime becomes their version.
sub _normalizeCache($self) {
    my $now = $self->_getTime();

    if(defined($self->{clearversion})) {
        $self->_seenVersion($self->{clearversion}->{cachetime});
    }

    foreach my $ckey (keys %{$self->{cache}}) {
        my $entry = $self->{cache}->{$ckey};
        if(!defined($entry->{cachetime}) || !looks_like_number($entry->{cachetime})) {
            $entry->{cachetime} = $now;
        }
        $entry->{cachetime} = sprintf('%.6f', $entry->{cachetime});
        if(!defined($entry->{serverid}) || $entry->{serverid} eq '') {
            $entry->{serverid} = '-';
        }
        $entry->{deleted} = (defined($entry->{deleted}) && $entry->{deleted}) ? 1 : 0;
        if(!defined($entry->{accesstime}) || !looks_like_number($entry->{accesstime}) || !$entry->{accesstime}) {
            # Old versions synced deleted entries without an access time
            $entry->{accesstime} = $entry->{deleted} ? $entry->{cachetime} : $now;
        }
        if(!defined($entry->{announced})) {
            $entry->{announced} = 0;
        }
        if(!defined($entry->{data})) {
            $entry->{data} = '';
        }
        $self->_seenVersion($entry->{cachetime});
    }

    return;
}

sub _inplaceUpgrade($self, $fname) {
    my %clackscache;
    my %clackscachetime;
    my %clackscacheaccesstime;

    print "Inplace-upgrading persistance file $fname...\n";

    my $now = $self->_getTime();

    # Use old loader algorithm to load file
    if(open(my $ifh, '<', $fname)) {
        my $line = <$ifh>;
        my $timestampline = <$ifh>;
        my $accesstimeline = <$ifh>;
        my $endline = <$ifh>;
        my $needupgrade = 0;
        close $ifh;

        chomp $line;
        chomp $timestampline;
        chomp $accesstimeline;

        if(!defined($endline) && $accesstimeline eq 'ENDBYTES') {
            $endline = 'ENDBYTES';
            $accesstimeline = '';
            $needupgrade = 1;
        } else {
            chomp $endline;
        }

        if(!defined($line) || !defined($timestampline) || $endline ne 'ENDBYTES') {
            carp("Invalid persistance file " . $fname . "! File is incomplete!");
            return false; # Fail
        }

        my $loadok = 0;

        if($line ne '') {
            eval { ## no critic (ErrorHandling::RequireCheckingReturnValueOfEval)
                $line = decode_base64($line);
                $line = Load($line);
                $loadok = 1;
            };
            if(!$loadok) {
                carp("Invalid persistance file " . $fname . "! Failed to decode data line!");
                return false; # Fail
            }
        }
        %clackscache = %{$line};

        # Mark all data as current as a fallback
        foreach my $key (keys %clackscache) {
            $clackscachetime{$key} = $now;
        }

        if($timestampline ne '') {
            $loadok = 0;
            eval { ## no critic (ErrorHandling::RequireCheckingReturnValueOfEval)
                $timestampline = decode_base64($timestampline);
                $timestampline = Load($timestampline);
                $loadok = 1;
            };
            if(!$loadok) {
                carp("Invalid persistance file " . $fname . "! Failed to decode timestamp line, using current time!");
                return false; # Fail
            } else {
                my %clackstemp = %{$timestampline};
                foreach my $key (keys %clackstemp) {
                    $clackscachetime{$key} = $clackstemp{$key};
                }
            }
        }

        if($needupgrade) {
            print "Pre-Version 22 persistance file detected. Upgrading automatically.\n";
            foreach my $key (keys %clackscache) {
                $clackscacheaccesstime{$key} = $now;
            }
        } elsif($accesstimeline ne '') {
            $loadok = 0;
            eval { ## no critic (ErrorHandling::RequireCheckingReturnValueOfEval)
                $accesstimeline = decode_base64($accesstimeline);
                $accesstimeline = Load($accesstimeline);
                $loadok = 1;
            };
            if(!$loadok) {
                carp("Invalid persistance file " . $fname . "! Failed to decode timestamp line, using current time!");
                return false; # Fail
            } else {
                %clackscacheaccesstime = %{$accesstimeline};
            }
        }
    } else {
        # Fail
        return false;
    }

    # Turn into new format
    my %cache;
    # not-deleted sets
    foreach my $key (keys %clackscache) {
        my $cachetime = $now;
        my $accesstime = $now;
        if(defined($clackscachetime{$key})) {
            $cachetime = $clackscachetime{$key};
        }
        if(defined($clackscacheaccesstime{$key})) {
            $accesstime = $clackscacheaccesstime{$key};
        }
        $cache{$key} = {
            data => $clackscache{$key},
            cachetime => $cachetime,
            accesstime => $accesstime,
            deleted => 0,
        };
    }

    # deleted sets
    foreach my $key (keys %clackscachetime) {
        if(defined($cache{$key})) {
            # not deleted
            next;
        }

        my $cachetime = $clackscachetime{$key};
        my $accesstime = $now;
        if(defined($clackscacheaccesstime{$key})) {
            $accesstime = $clackscacheaccesstime{$key};
        }
        $cache{$key} = {
            data => '',
            cachetime => $cachetime,
            accesstime => $accesstime,
            deleted => 1,
        };
    }

    my $converted = chr(0) . 'CLACKSV3' . Dump(\%cache) . chr(0) . 'CLACKSV3';
    $self->_writeBinFile($fname, $converted);

    print "...upgrade complete.\n";

    return true;
}

sub _addInterclacksLink($self) {
    my $now = $self->_getTime();

    my $mcid;
    if(defined($self->{config}->{master}->{socket})) {
        $mcid = 'unixdomainsocket:interclacksmaster';
    } else {
        $mcid = $self->{config}->{master}->{ip}->[0] . ':' . $self->{config}->{master}->{port};
    }
    if(!defined($self->{clients}->{$mcid}) && $self->{nextinterclackscheck} < $now) {
        $self->{nextinterclackscheck} = $now + $self->{config}->{interclacksreconnecttimeout} + int(rand(10));

        print "Connect to master\n";
        my $msocket;

        if(defined($self->{config}->{master}->{socket})) {
            $msocket = IO::Socket::UNIX->new(
                Peer => $self->{config}->{master}->{socket}->[0],
                Type => SOCK_STREAM,
            );
        } else {
            $msocket = IO::Socket::IP->new(
                PeerHost => $self->{config}->{master}->{ip}->[0],
                PeerPort => $self->{config}->{master}->{port},
                Type => SOCK_STREAM,
                Timeout => 5,
            );
        }
        if(!defined($msocket)) {
            print STDERR "Can't connect to MASTER via interclacks!\n";
        } else {
            print "connected to master\n";
            my $sslpending = 0;

            if(ref $msocket ne 'IO::Socket::UNIX') {
                # ONLY USE SSL WHEN RUNNING OVER THE NETWORK
                # There is simply no point in running it over a local socket.
                # The handshake itself is done in _continueHandshake()
                $msocket->blocking(0);
                my $encrypted = IO::Socket::SSL->start_SSL($msocket,
                                                           SSL_verify_mode => SSL_VERIFY_NONE,
                                                           SSL_startHandshake => 0,
                );
                if(!$encrypted) {
                    print STDERR "startSSL failed (interclacks master): ", $SSL_ERROR, "\n";
                    $self->_safeCloseSocket($msocket);
                    return;
                }
                $sslpending = 1;
            }

            $msocket->blocking(0);
            #binmode($msocket, ':bytes');
            my %tmp = (
                buffer  => '',
                charbuffer => [],
                listening => {},
                socket => $msocket,
                lastping => $now,
                mirror => 0,
                outbuffer => "CLACKS PageCamel $VERSION in interclacks client mode\r\n" .  # Tell the server we are using PageCamel Interclacks...
                             "OVERHEAD A " . $self->{authtoken} . "\r\n" .              # ...send Auth token
                             "OVERHEAD I $INTERCLACKS_PROTOCOL " . $self->{serverid} . "\r\n", # ...and turn interclacks master mode ON on remote side
                clientinfo => 'Interclacks link',
                sslpending => $sslpending,
                sslwantwrite => 0,
                peerid => '',
                interclacks => 1,
                interclacksclient => 1,
                lastinterclacksping => $now,
                lastmessage => $now,
                authtimeout => $now + $self->{config}->{authtimeout},
                authok => 0,
                failtime => 0,
                writefailtime => 0,  # streak-start time for stalled writes; 0 = no streak in progress
                outmessages => [],
                inmessages => [],
                messagedelay => 0,
                inmessagedelay => 0,
                outmessagedelay => 0,
                permissions => {
                    read => 1,
                    write => 1,
                    manage => 1,
                    interclacks => 1,
                },
            );

            if(defined($self->{config}->{master}->{ip})) {
                $tmp{host} = $self->{config}->{master}->{ip}->[0];
                $tmp{port} = $self->{config}->{master}->{port};
            }
            $self->{clients}->{$mcid} = \%tmp;
            $msocket->_setClientID($mcid);
            $self->{selector}->add($msocket);

            $self->{workCount}++;
        }
    }
    return;
}

sub _addNewClients($self) {
    my $now = $self->_getTime();
    foreach my $tcpsocket (@{$self->{tcpsockets}}) {
        # Drain the listen queue rather than accepting one connection per iteration.
        # The listener is non-blocking, so accept() returns undef once the queue is empty.
        # This prevents a burst of connects from being rejected at the kernel level when
        # the backlog fills up while the main loop is busy elsewhere.
        my $acceptedThisCycle = 0;
        while(1) {
            # Hard cap to keep one rogue burst from monopolising the loop and starving
            # existing clients. Any remaining pending connects will be picked up in the
            # next runOnce() iteration.
            last if($acceptedThisCycle >= 64);

            my $clientsocket = $tcpsocket->accept;
            if(!defined($clientsocket)) {
                # EAGAIN/EWOULDBLOCK (no more pending) or a transient error like
                # ECONNABORTED (peer RST between the kernel queueing the connection
                # and our accept). Either way, stop draining this listener.
                last;
            }
            $acceptedThisCycle++;

            $clientsocket->blocking(0);

            # Build a guaranteed-unique CID. The previous "$now:$rand(1_000_000)" scheme
            # had a 50% birthday collision chance after ~1180 connects in the same
            # second, and TCP CIDs based on $peerhost:$peerport collide whenever the
            # kernel reuses an ephemeral port. A process-monotonic serial fixes both.
            my $serial = $self->_nextClientSerial();
            my ($cid, $chost, $cport);
            if(ref $tcpsocket eq 'IO::Socket::UNIX') {
                $chost = 'unixdomainsocket';
                $cport = $now . ':' . $serial;
            } else {
                ($chost, $cport) = ($clientsocket->peerhost, $clientsocket->peerport);
                # Append the serial so a reused ephemeral port can never alias an
                # existing or recently-disconnected client.
                $cport .= ':' . $serial;
            }
            $cid = "$chost:$cport";
            print "Got a new client $cid!\n";
            foreach my $debugcid (keys %{$self->{clients}}) {
                if($self->{clients}->{$debugcid}->{mirror}) {
                    $self->{clients}->{$debugcid}->{outbuffer} .= "DEBUG CONNECTED=" . $cid . "\r\n";
                }
            }

            my $sslpending = 0;
            if(ref $clientsocket ne 'IO::Socket::UNIX') {
                # ONLY USE SSL WHEN RUNNING OVER THE NETWORK
                # There is simply no point in running it over a local socket.
                my $encrypted = IO::Socket::SSL->start_SSL($clientsocket,
                                                           SSL_server => 1,
                                                           SSL_startHandshake => 0, # see _continueHandshake()
                                                           SSL_cert_file => $self->{config}->{ssl}->{cert},
                                                           SSL_key_file => $self->{config}->{ssl}->{key},
                                                           SSL_cipher_list => 'ALL:!ADH:!RC4:+HIGH:+MEDIUM:!LOW:!SSLv2:!SSLv3!EXPORT',
                                                           SSL_create_ctx_callback => sub {
                                                                my $ctx = shift;

                                                                # Enable workarounds for broken clients
                                                                Net::SSLeay::CTX_set_options($ctx, &Net::SSLeay::OP_ALL); ## no critic (Subroutines::ProhibitAmpersandSigils)

                                                                # Disable session resumption completely
                                                                Net::SSLeay::CTX_set_session_cache_mode($ctx, $SSL_SESS_CACHE_OFF);

                                                                # Disable session tickets
                                                                Net::SSLeay::CTX_set_options($ctx, &Net::SSLeay::OP_NO_TICKET); ## no critic (Subroutines::ProhibitAmpersandSigils)
                                                            },
                );
                if(!$encrypted) {
                    # Critical: must close the accepted FD here. Without this every
                    # failed handshake (port scan, RST during handshake, mismatched
                    # cert, slow client) leaks one OS file descriptor. After enough
                    # leaks the process hits RLIMIT_NOFILE and accept() begins
                    # returning undef forever, which looks like the server has hung.
                    print STDERR "startSSL failed for $cid: ", $SSL_ERROR, "\n";
                    $self->_safeCloseSocket($clientsocket);
                    next;
                }
                $sslpending = 1;
            }

            $clientsocket->blocking(0);
            my %tmp = (
                buffer  => '',
                charbuffer => [],
                listening => {},
                socket => $clientsocket,
                lastping => $now,
                mirror => 0,
                outbuffer => "CLACKS PageCamel $VERSION\r\n" .
                             "OVERHEAD M Authentication required\r\n",  # Informal message
                clientinfo => 'UNKNOWN',
                sslpending => $sslpending,
                sslwantwrite => 0,
                peerid => '',
                host => $chost,
                port => $cport,
                interclacks => 0,
                interclacksclient => 0,
                lastinterclacksping => 0,
                lastmessage => $now,
                authtimeout => $now + $self->{config}->{authtimeout},
                authok => 0,
                failtime => 0,
                writefailtime => 0,  # streak-start time for stalled writes; 0 = no streak in progress
                outmessages => [],
                inmessages => [],
                inmessagedelay => 0,
                outmessagedelay => 0,
                permissions => {
                    read => 0,
                    write => 0,
                    manage => 0,
                    interclacks => 0,
                },
            );
            if(0 && $self->{isDebugging}) {
                $tmp{authok} = 1;
                $tmp{outbuffer} .= "OVERHEAD M debugmode_auth_not_really_required\r\n"
            }

            # Defence in depth: the serial counter already guarantees uniqueness, but if
            # something ever did produce a duplicate CID we must NOT silently overwrite
            # the existing entry — that would leak the previous socket from the selector
            # forever. Log loudly, close the new socket, and drop it. The server keeps
            # running (no die/croak — see feedback memory).
            if(defined($self->{clients}->{$cid})) {
                print STDERR "INTERNAL: duplicate CID $cid generated; dropping new connection to avoid orphaning the existing one.\n";
                $self->_safeCloseSocket($clientsocket);
                next;
            }

            $self->{clients}->{$cid} = \%tmp;
            $clientsocket->_setClientID($cid);
            $self->{selector}->add($clientsocket);
            $self->{workCount}++;
        }
    }

    return;
}

sub _disconnectClients($self) {
    my $now = $self->_getTime();

    # Check if there are any clients to disconnect...
    my $pingtime = $now - $self->{config}->{pingtimeout};
    my $interclackspingtime = $now - $self->{config}->{interclackspingtimeout};
    my $interclackspinginterval = $now - int($self->{config}->{interclackspingtimeout} / 3);
    foreach my $cid (keys %{$self->{clients}}) {
        # NOTE: We deliberately do NOT call $socket->connected here.
        #
        # IO::Socket::connected is a thin wrapper around getpeername(), which
        # returns the cached peer address as long as the kernel still has any
        # connection state for the socket. That means it returns TRUE in exactly
        # the cases we most want to detect:
        #   - peer closed cleanly (TCP FIN / Unix EOF, socket in CLOSE_WAIT)
        #   - peer process crashed (kernel sent FIN on its behalf)
        #   - peer machine vanished without sending FIN (TCP only; getpeername
        #     keeps returning the cached address indefinitely)
        # It only returns FALSE on RST (TCP) or never-connected sockets — and
        # those cases are already detected by the other three paths below:
        #   - sysread() returning 0 in _clientInput  -> EOF / FIN / EOF-on-RST
        #   - syswrite() returning EPIPE/ECONNRESET in _clientOutput
        #   - the 60s server-side NOP\r\n keepalive in _clientOutput, which
        #     forces a syswrite even on idle connections so a dead peer is
        #     surfaced within 60 seconds without depending on client traffic
        # Using $socket->connected here gave a misleading "alive" signal in
        #   exactly the scenarios it was supposed to catch (FIN/CLOSE_WAIT),
        #   so it's been removed. Both TCP and Unix-domain-socket peers are
        #   now detected exclusively via the I/O paths.
        #if(!$self->{clients}->{$cid}->{socket}->connected) {
        #    push @{$self->{toremove}}, $cid;
        #    next;
        #}
        if(!$self->{clients}->{$cid}->{interclacks}) {
            if($self->{clients}->{$cid}->{lastping} > 0 && $self->{clients}->{$cid}->{lastping} < $pingtime) {
                $self->_evalsyswrite($self->{clients}->{$cid}->{socket}, "\r\nTIMEOUT\r\n");
                push @{$self->{toremove}}, $cid;
                next;
            }
        } else {
            if($self->{clients}->{$cid}->{lastping} < $interclackspingtime) {
                $self->_evalsyswrite($self->{clients}->{$cid}->{socket}, "\r\nTIMEOUT\r\n");
                push @{$self->{toremove}}, $cid;
                next;
            }
        }

        if($self->{clients}->{$cid}->{interclacks} && $self->{clients}->{$cid}->{lastinterclacksping} < $interclackspinginterval) {
            $self->{clients}->{$cid}->{lastinterclacksping} = $now;
            $self->{clients}->{$cid}->{outbuffer} .= "PING\r\n";
        }

        # Stalled-write check: we have data we want to send but every syswrite
        # has been failing (EAGAIN / 0 bytes) since writefailtime — i.e., the
        # client isn't draining their kernel receive buffer. After
        # stalledwritetimeout seconds of no forward progress, give up. NOPING
        # does NOT bypass this: it's about delivery capacity, not heartbeat.
        if($self->{clients}->{$cid}->{writefailtime} > 0) {
            my $stalledtimeout = $self->{clients}->{$cid}->{interclacks}
                ? $self->{config}->{interclacksstalledwritetimeout}
                : $self->{config}->{stalledwritetimeout};
            if(($now - $self->{clients}->{$cid}->{writefailtime}) > $stalledtimeout) {
                print STDERR "Client $cid stalled write for >${stalledtimeout}s — disconnecting\n";
                # _evalsyswrite is best-effort here; if the kernel buffer is
                # already full this notification will just be discarded, which
                # is fine — we're tearing the connection down anyway.
                $self->_evalsyswrite($self->{clients}->{$cid}->{socket}, "\r\nTIMEOUT\r\n");
                push @{$self->{toremove}}, $cid;
                next;
            }
        }

        if(!$self->{clients}->{$cid}->{authok} && $self->{clients}->{$cid}->{authtimeout} < $now) {
            # Authentication timeout!
            push @{$self->{toremove}}, $cid;
        }
    }

    # ...and disconnect them
    if(scalar @{$self->{toremove}}) {
        # Make sure we handle any last messages, or at least try to. This should allow us to at least try to adhere to the
        # protocol in some cases (auth failure, etc)
        $self->_outboxToClientBuffer();
        for(1..5) {
            my $anyremaining = 0;
            my %flushed;
            foreach my $cid (@{$self->{toremove}}) {
                next if($flushed{$cid});
                $flushed{$cid} = 1;
                next if(!defined($self->{clients}->{$cid}));
                next if(!length($self->{clients}->{$cid}->{outbuffer}));
                next if($self->{clients}->{$cid}->{sslpending}); # Can't send anything yet
                $anyremaining = 1;
                print "Flushing $cid for removal...\n";
                $self->_clientOutput($cid);
            }
            # Break out of the flush loop as soon as every outbuffer is drained,
            # rather than always sleeping the full 5*20ms = 100ms per disconnect batch.
            last if(!$anyremaining);
            sleep(0.02);
        }
    }

    while((my $cid = shift @{$self->{toremove}})) {
        # In some circumstances, there may be multiple @{$self->{toremove}} entries for the same client. Ignore them...
        if(defined($self->{clients}->{$cid})) {
            print "Removing client $cid\n";
            foreach my $debugcid (keys %{$self->{clients}}) {
                if($self->{clients}->{$debugcid}->{mirror}) {
                    $self->{clients}->{$debugcid}->{outbuffer} .= "DEBUG DISCONNECTED=" . $cid . " (" . length($self->{clients}->{$cid}->{outbuffer}) . " bytes discarded from outbuffer)\r\n";
                    if($self->{clients}->{$cid}->{interclacksclient} && $self->{interclackslock}) {
                        $self->{clients}->{$debugcid}->{outbuffer} .= "DEBUG DISCONNECTED=" . $cid . " (Unlocking interclacks mid-sync)\r\n";
                    }
                }
            }

            if($self->{clients}->{$cid}->{interclacksclient} && $self->{interclackslock}) {
                print "...this one is interclacks master and has us locked - UNLOCKING mid-sync!\n";
                $self->{interclackslock} = 0;
            }

            # Always remove from selector AND explicitly close. Without the close,
            # IO::Select keeps the handle reference alive (so GC never fires), the
            # OS FD stays open, and after enough churn the process hits its FD limit.
            my $socket = $self->{clients}->{$cid}->{socket};
            eval { ## no critic (ErrorHandling::RequireCheckingReturnValueOfEval)
                $self->{selector}->remove($socket);
            };
            $self->_safeCloseSocket($socket);
            delete $self->{clients}->{$cid};
            #print "# Clients left: ", scalar keys %{$self->{clients}}, "\n";
        }

        $self->{workCount}++;
    }

    return;
}

sub _clientInput($self) {
    my $now = $self->_getTime();

    # **** READ FROM CLIENTS ****
    #
    # {outbuffer}, not {buffer}. {buffer} is the INBOUND partial-line
    # accumulator (filled a character at a time further down, and reported as
    # INBUFFER_LENGTH by CLIENTLIST), so this test used to shorten the
    # timeout when a client was midway through sending us a line - and never
    # fired for the case it is named after and exists for, which is output we
    # are still holding.
    #
    my $hasoutbufferwork = 0;
    foreach my $cid (keys %{$self->{clients}}) {
        if($self->{clients}->{$cid}->{sslpending}) {
            # Nothing can be sent before the TLS handshake is done
            next if(!$self->{clients}->{$cid}->{sslwantwrite});
            $hasoutbufferwork = 1;
            last;
        }
        if(length($self->{clients}->{$cid}->{outbuffer}) > 0) {
            # Found some work to do
            $hasoutbufferwork = 1;
            last;
        }
    }
    #
    # HOW LONG WE ARE WILLING TO WAIT HERE IS THE ONLY THROTTLE THERE IS.
    #
    # run() used to sleep() on top of this select, which is the one way of
    # idling that cannot be interrupted: during that sleep the process was
    # waiting on nothing, and a request that had already arrived sat in the
    # kernel buffer until the loop came back around. The throttle now
    # lengthens THIS timeout instead. It buys exactly the same idle CPU and
    # costs nothing, because a byte from any client - or a connect on any
    # listener, which is why they are in the selector - returns immediately.
    #
    # 0.5s remains the floor, so a server that is merely between requests
    # behaves precisely as it always did; throttle.maxsleep only ever extends
    # the wait beyond that, once genuinely idle.
    #
    my $selecttimeout = 0.5; # Half a second
    my $throttled = $self->{usleep} / 1000; # usleep is in milliseconds
    if($throttled > $selecttimeout) {
        $selecttimeout = $throttled;
    }
    if($hasoutbufferwork) {
        # We are holding data a client has not taken yet: come back promptly
        # and try the write again.
        $selecttimeout = 0.05;
    }

    my @inclients = $self->{selector}->can_read($selecttimeout);

    foreach my $cid (keys %{$self->{clients}}) {
        next if(!$self->{clients}->{$cid}->{sslpending});
        next if(contains($cid, $self->{toremove}));
        $self->_continueHandshake($cid);
    }

    foreach my $clientsocket (@inclients) {
        # A readable LISTENER means a pending connection, which is
        # _addNewClients()' job, not ours. It is in the selector only so that
        # a connect can cancel the wait above.
        next if($self->{listenerlookup}->{$clientsocket});

        my $cid = $clientsocket->_getClientID();

        # Skip if client already marked for removal or doesn't exist
        next if(!defined($self->{clients}->{$cid}));
        next if(contains($cid, $self->{toremove}));
        next if($self->{clients}->{$cid}->{sslpending});

        my $totalread = 0;
        my $readchunksleft = 3;
        while(1) {
            my $rawbuffer;
            my $bytes;
            my $readok = 0;
            eval { ## no critic (ErrorHandling::RequireCheckingReturnValueOfEval)
                $bytes = sysread($self->{clients}->{$cid}->{socket}, $rawbuffer, 1_000_000); # Read at most 1 Meg at a time
                $readok = 1;
            };
            if(!$readok) {
                # Exception during read - disconnect
                push @{$self->{toremove}}, $cid;
                last;
            }
            if(!defined($bytes)) {
                # undef = error, check if temporary (EAGAIN/EWOULDBLOCK) or permanent
                if(!$ERRNO{EAGAIN} && !$ERRNO{EWOULDBLOCK}) {
                    # Permanent error - disconnect
                    push @{$self->{toremove}}, $cid;
                }
                last;
            }
            if($bytes == 0) {
                # EOF - peer closed connection, disconnect immediately
                push @{$self->{toremove}}, $cid;
                last;
            }
            # $bytes > 0, we have data
            $totalread += $bytes;
            push @{$self->{clients}->{$cid}->{charbuffer}}, split//, $rawbuffer;
            $readchunksleft--;
            if(!$readchunksleft) {
                last;
            }
        }
        
        # Check if we could read data from a socket that was marked as readable.
        # Thanks to SSL, this might occasionally fail. Don't bail out at the first
        # error, only if the condition persists for readfailtimeout seconds.
        # Note: EOF and permanent errors are now handled above, so this failtime
        # is mainly for SSL renegotiation edge cases and slow connections.
        if($totalread) {
            # Data received - reset fail timer
            $self->{clients}->{$cid}->{failtime} = 0;
        } else {
            # Socket marked readable but no data
            # Use longer timeout for interclacks connections (higher latency, more critical)
            my $failtimeout = $self->{clients}->{$cid}->{interclacks}
                ? $self->{config}->{interclacksreadfailtimeout}
                : $self->{config}->{readfailtimeout};

            if($self->{clients}->{$cid}->{failtime} == 0) {
                # First failure in this streak - record the time
                $self->{clients}->{$cid}->{failtime} = $now;
            } elsif(($now - $self->{clients}->{$cid}->{failtime}) > $failtimeout) {
                # Failure streak has exceeded timeout threshold
                push @{$self->{toremove}}, $cid;
            }
        }
    }

    return;
}

# $forceclientid let's us "force" working on a specific client only
sub _clientOutput($self, $forceclientid = '') {
    my $now = $self->_getTime();
    
    # **** WRITE TO CLIENTS ****
    foreach my $cid (keys %{$self->{clients}}) {
        if($forceclientid ne '' && $forceclientid ne $cid) {
            next;
        }
        if($cid ne $forceclientid && contains($cid, $self->{toremove})) {
            next;
        }
        next if($self->{clients}->{$cid}->{sslpending});
        if(length($self->{clients}->{$cid}->{outbuffer})) {
            $self->{clients}->{$cid}->{lastmessage} = $now;
        } elsif(($self->{clients}->{$cid}->{lastmessage} + 60) < $now) {
            $self->{clients}->{$cid}->{lastmessage} = $now;
            $self->{clients}->{$cid}->{outbuffer} .= "NOP\r\n"; # send "No OPerations" command, just to
                                                      # check if socket is still open
        }

        next if(!length($self->{clients}->{$cid}->{outbuffer}));

        # Output bandwidth-limited stuff, in as big chunks as possible
        my $written;
        $self->{workCount}++;
        eval { ## no critic (ErrorHandling::RequireCheckingReturnValueOfEval)
            $written = syswrite($self->{clients}->{$cid}->{socket}, $self->{clients}->{$cid}->{outbuffer});
        };
        if($EVAL_ERROR) {
            print STDERR "Write error: $EVAL_ERROR\n";
            # Peer is unreachable; discard any pending bytes so the flush loop
            # in _disconnectClients() doesn't burn its full 5*20ms budget
            # retrying syswrites that will never succeed.
            $self->{clients}->{$cid}->{outbuffer} = '';
            push @{$self->{toremove}}, $cid;
            next;
        }
        if(!defined($written)) {
            # syswrite returned undef - check error type
            if($ERRNO{EPIPE}) {
                # Peer closed connection — discard the outbuffer for the same
                # reason as above (no point trying to deliver to a dead peer
                # 5 times in the upcoming flush loop).
                print STDERR "Client $cid: connection closed by peer (EPIPE)\n";
                $self->{clients}->{$cid}->{outbuffer} = '';
                push @{$self->{toremove}}, $cid;
                next;
            } elsif(!$ERRNO{EAGAIN} && !$ERRNO{EWOULDBLOCK}) {
                # Other permanent error (ECONNRESET, ENOTCONN, etc.) — same
                # treatment: connection is gone, drop pending data.
                print STDERR "Write error for $cid: $ERRNO\n";
                $self->{clients}->{$cid}->{outbuffer} = '';
                push @{$self->{toremove}}, $cid;
                next;
            }
            # EAGAIN/EWOULDBLOCK - kernel send buffer is full and the peer
            # isn't draining it right now. Start (or continue) the stalled-
            # write streak; _disconnectClients() will pull the plug if it
            # exceeds stalledwritetimeout. We don't reset it here — only a
            # successful (>0 byte) write resets the counter.
            if($self->{clients}->{$cid}->{writefailtime} == 0) {
                $self->{clients}->{$cid}->{writefailtime} = $now;
            }
            next;
        }
        if(!$self->{clients}->{$cid}->{socket}->opened || $self->{clients}->{$cid}->{socket}->error) {
            print STDERR "Socket error for $cid\n";
            # Socket is in an error state; discard the outbuffer.
            $self->{clients}->{$cid}->{outbuffer} = '';
            push @{$self->{toremove}}, $cid;
            next;
        }

        if(defined($written) && $written) {
            # Forward progress (any number of bytes accepted by the kernel)
            # clears the stalled-write streak. Even a small partial write means
            # the peer is reading.
            $self->{clients}->{$cid}->{writefailtime} = 0;
            if(length($self->{clients}->{$cid}->{outbuffer}) == $written) {
                $self->{clients}->{$cid}->{outbuffer} = '';
            } else {
                $self->{clients}->{$cid}->{outbuffer} = substr($self->{clients}->{$cid}->{outbuffer}, $written);
            }
        } elsif(defined($written) && $written == 0) {
            # Defined but zero bytes is rare on Linux but possible on some
            # platforms (treat as "no progress" — same semantics as EAGAIN).
            if($self->{clients}->{$cid}->{writefailtime} == 0) {
                $self->{clients}->{$cid}->{writefailtime} = $now;
            }
        }
    }

    return;
}

sub _cacheCleanup($self) {
    my $now = $self->_getTime();

    my $deletedtime = $now - $self->{config}->{deletedcachetime};
    my $staletime = $now - $self->{config}->{stalecachetime};
    foreach my $ckey (keys %{$self->{cache}}) {
        # Clean deleted entries. Ignore any non-"DELETED" entries as these are run from a different timer
        if($self->{cache}->{$ckey}->{deleted} && $self->{cache}->{$ckey}->{accesstime} < $deletedtime) {
            delete $self->{cache}->{$ckey};

            my %tmp = (
                sender => 'SERVERCACHE',
                type => 'DEBUG',
                data => 'CLEANDELETED=' . $ckey,
            );

            push @{$self->{outbox}}, \%tmp;
            $self->{savecache} = 1;
            next;
        }

        # Forget entries that have not been accesses in a long time (stale entries).
        # Ignore any "DELETED" entries, as these are run from a different timer
        if(!$self->{cache}->{$ckey}->{deleted} && $self->{cache}->{$ckey}->{accesstime} < $staletime) {
            delete $self->{cache}->{$ckey};

            my %tmp = (
                sender => 'SERVERCACHE',
                type => 'DEBUG',
                data => 'CLEANSTALE=' . $ckey,
            );

            push @{$self->{outbox}}, \%tmp;
            $self->{savecache} = 1;
            next;
        }
    }

    return;
}

sub _outboxToClientBuffer($self) {
    my $now = $self->_getTime();

    # Outbox contains the messages that have to be forwarded to the clients when listening (or when the connection is in interclacks mode)
    # We iterate over the outbox and put those messages into the output buffers of the corresponding client connection
    while((my $line = shift @{$self->{outbox}})) {
        $self->{workCount}++;
        foreach my $cid (keys %{$self->{clients}}) {
            if($line->{type} eq 'DEBUG' && $self->{clients}->{$cid}->{mirror}) {
                $self->{clients}->{$cid}->{outbuffer} .= "DEBUG " . $line->{sender} . "=". $line->{data} . "\r\n";
            }

            if($cid eq $line->{sender}) {
                next;
            }

            if($line->{type} ne 'DEBUG' && defined($self->{clients}->{$cid}->{listening}->{$line->{name}})) {
                # Just buffer in the clients outbuffers
                if($line->{type} eq 'NOTIFY') {
                    $self->{clients}->{$cid}->{outbuffer} .= "NOTIFY ". $line->{name} . "\r\n";
                } elsif($line->{type} eq 'SET') {
                    $self->{clients}->{$cid}->{outbuffer} .= "SET ". $line->{name} . "=" . $line->{value} . "\r\n";
                } elsif($line->{type} eq 'SETANDSTORE') {
                    # We forward SETANDSTORE as such only over interclacks connections. Basic clients don't have a cache,
                    # so we only send a SET command
                    if($self->{clients}->{$cid}->{interclacks}) {
                        $self->{clients}->{$cid}->{outbuffer} .= "SETANDSTORE ". $line->{name} . "=" . $line->{value} . "\r\n";
                    } else {
                        $self->{clients}->{$cid}->{outbuffer} .= "SET ". $line->{name} . "=" . $line->{value} . "\r\n";
                    }
                }
            }
        }
    }


    # Push all messages that can be released at this time into the corresponding char based output for each client
    foreach my $cid (keys %{$self->{clients}}) {
        while(scalar @{$self->{clients}->{$cid}->{outmessages}}) {
            last if($self->{clients}->{$cid}->{outmessages}->[0]->{releasetime} > $now);

            my $outmsg = shift @{$self->{clients}->{$cid}->{outmessages}};
            if($outmsg->{message} eq 'EXIT') {
                push @{$self->{toremove}}, $cid; # Disconnect the client
            } else {
                $self->{clients}->{$cid}->{outbuffer} .= $outmsg->{message} . "\r\n";
            }
        }
    }

    return;
}

sub _requirePermission($self, $cid, $type) {
    if(defined($self->{clients}->{$cid}->{permissions}->{$type}) && $self->{clients}->{$cid}->{permissions}->{$type}) {
        # Permission OK
        return 1;
    }

    # Do NOT forward the refused command. Other servers trust our interclacks link and would run it.
    $self->{sendinterclacks} = 0;

    my $now = $self->_getTime();
    push @{$self->{clients}->{$cid}->{outmessages}}, {releasetime => $now + $self->{clients}->{$cid}->{outmessagedelay}, message => 'OVERHEAD E permission_denied'};

    return 0;
}

sub _handleMessageOverhead($self, $cid, $inmsg) {
    my $now = $self->_getTime();

    if($inmsg =~ /^OVERHEAD\ (.+?)\ (.+)/) {
        my ($flags, $value) = ($1, $2);
        $self->{sendinterclacks} = 0;
        my @flagparts = split//, $flags;
        my %parsedflags;
        my %newflags;
        foreach my $key (sort keys %overheadflags) {
            if(contains($key, \@flagparts)) {
                $parsedflags{$overheadflags{$key}} = 1;
                $newflags{$overheadflags{$key}} = 1;
            } else {
                $parsedflags{$overheadflags{$key}} = 0;
                $newflags{$overheadflags{$key}} = 0;
            }
        }

        if($parsedflags{auth_token}) {
            if(defined($self->{userlist}->{$value})) {
                $self->{clients}->{$cid}->{authok} = 1;

                # Copy user permissions to client session
                foreach my $key (qw[read write manage interclacks]) {
                    $self->{clients}->{$cid}->{permissions}->{$key} = $self->{userlist}->{$value}->{$key};
                }

                #$self->{clients}->{$cid}->{outbuffer} .= "OVERHEAD O Welcome!\r\n";
                push @{$self->{clients}->{$cid}->{outmessages}}, {releasetime => $now + $self->{clients}->{$cid}->{outmessagedelay}, message => 'OVERHEAD O Welcome!'};
                return true; # NO LOGGING OF CREDENTIALS
            } else {
                $self->{clients}->{$cid}->{authok} = 0;
                #$self->{clients}->{$cid}->{outbuffer} .= "OVERHEAD F Login failed!\r\n";
                push @{$self->{clients}->{$cid}->{outmessages}}, {releasetime => $now + $self->{clients}->{$cid}->{outmessagedelay}, message => 'OVERHEAD F Login failed!'};
                push @{$self->{clients}->{$cid}->{outmessages}}, {releasetime => $now + $self->{clients}->{$cid}->{outmessagedelay}, message => 'EXIT'};
                push @{$self->{toremove}}, $cid; # Disconnect the client
                return true; # NO LOGGING OF CREDENTIALS
            }
        }

        # Ignore other command when not authenticated
        if(!$self->{clients}->{$cid}->{authok}) {
            return true;
        }

        if($parsedflags{lock_for_sync} && $self->{clients}->{$cid}->{interclacksclient}) {
            return true unless($self->_requirePermission($cid, 'interclacks'));
            if($value) {
                if($self->{clients}->{$cid}->{peerid} eq '') {
                    # Master did not tell us its protocol version and ID. Must be an old version.
                    $self->_checkInterclacksPeer($cid, '');
                    return true;
                }
                print "Interclacks sync lock ON.\n";
                $self->{interclackslock} = 1;
            } else {
                print "Interclacks sync lock OFF.\n";
                $self->{interclackslock} = 0;

                # Send server our keys AFTER we got everything FROM the server (e.g. after unlock)
                $self->_sendFullSync($cid);
            }
            $parsedflags{forward_message} = 0; # Don't forward
            $newflags{return_to_sender} = 0; # Don't return to sender
        }

        if($parsedflags{close_all_connections} && $value) {
            return true unless($self->_requirePermission($cid, 'manage'));
            foreach my $closecid (keys %{$self->{clients}}) {
                if($self->{clients}->{$closecid}->{interclacks} && $parsedflags{forward_message}) {
                    $self->_evalsyswrite($self->{clients}->{$closecid}->{socket}, "\r\nOVERHEAD GC 1\r\n");
                }
                $self->_evalsyswrite($self->{clients}->{$closecid}->{socket}, "\r\nQUIT\r\n");
                push @{$self->{toremove}}, $closecid;
            }
            $parsedflags{forward_message} = 0; # Already forwarded where needed
        }

        if($parsedflags{shutdown_service}) {
            return true unless($self->_requirePermission($cid, 'manage'));
            $value = 0 + $value;
            if($value > 0) {
                $self->{shutdowntime} = $value + $now;
                print STDERR "Shutting down in $value seconds\n";
            }
        }
        if($parsedflags{discard_message}) {
            $self->{discardafterlogging} = 1;
        }
        if($parsedflags{no_logging}) {
            $self->{nodebug} = 1;
        }

        if($parsedflags{error_message}) {
            print STDERR 'ERROR from ', $cid, ': ', $value, "\n";
        }

        if($parsedflags{set_interclacks_mode}) {
            return true unless($self->_requirePermission($cid, 'interclacks'));
            $newflags{forward_message} = 0;
            $newflags{return_to_sender} = 0;

            if($value) {
                return true unless($self->_checkInterclacksPeer($cid, $value));
                if($self->{clients}->{$cid}->{interclacksclient}) {
                    # Answer from our master, sync starts next
                    return true;
                }

                $self->{clients}->{$cid}->{interclacks} = 1;
                $self->{clients}->{$cid}->{lastping} = $now;

                $self->{clients}->{$cid}->{outbuffer} .= "CLACKS PageCamel $VERSION in interclacks master mode\r\n" .  # Tell client we are in interclacks master mode
                                               "OVERHEAD M Authentication required\r\n" .                 # Informal message
                                               "OVERHEAD A " . $self->{authtoken} . "\r\n" .              # ...and send Auth token...
                                               "OVERHEAD I $INTERCLACKS_PROTOCOL " . $self->{serverid} . "\r\n" . # ...tell client who we are...
                                               "OVERHEAD L 1\r\n";                                       # ...and lock client for sync

                $self->_sendFullSync($cid);

                $self->{clients}->{$cid}->{outbuffer} .= "OVERHEAD L 0\r\n"; # unlock client after sync
                $self->{clients}->{$cid}->{outbuffer} .= "PING\r\n";
                $self->{clients}->{$cid}->{lastinterclacksping} = $now;
            } else {
                $self->{clients}->{$cid}->{interclacks} = 0;
                $self->{clients}->{$cid}->{lastping} = $now;
            }
        }

        my $newflagstring = '';
        $newflags{return_to_sender} = 0;

        foreach my $key (sort keys %overheadflags) {
            next if($key eq 'Z');
            if($newflags{$overheadflags{$key}}) {
                $newflagstring .= $key;
            }
        }
        if($newflagstring eq '') {
            $newflagstring = 'Z';
        }

        if($parsedflags{forward_message}) {
            return true unless($self->_requirePermission($cid, 'write'));
            foreach my $overheadcid (keys %{$self->{clients}}) {
                next if($cid eq $overheadcid && !$parsedflags{return_to_sender});

                $self->{clients}->{$overheadcid}->{outbuffer} .= "OVERHEAD $newflagstring $value\r\n";
            }
        }

        return true;
    }

    return false;
}

sub _handleMessageCaching($self, $cid, $inmsg) {
    my $now = $self->_getTime();

    if($inmsg =~ /^KEYVERSION\ (\S+)\ (\S+)\ (\S+)\ ([UDSI])\ (.+?)\=(.*)/) {
        my ($timestamp, $serverid, $age, $mode, $ckey, $cval) = ($1, $2, $3, $4, $5, $6);
        return true unless($self->_requirePermission($cid, 'interclacks'));
        $self->{clients}->{$cid}->{lastping} = $now; # KEYVERSION acts as a PING as well
        $self->_handleKeyversion($cid, $timestamp, $serverid, $age, $mode, $ckey, $cval);
    } elsif($inmsg =~ /^CLEARVERSION\ (\S+)\ (\S+)/) {
        my ($timestamp, $serverid) = ($1, $2);
        return true unless($self->_requirePermission($cid, 'interclacks'));
        $self->{sendinterclacks} = 0;
        if(looks_like_number($timestamp)) {
            $self->_seenVersion($timestamp);
            if(!defined($self->{clearversion}) || $self->_compareVersion($timestamp, $serverid, $self->{clearversion}) > 0) {
                $self->_clearCache($timestamp, $serverid);
                $self->{sendinterclacks} = 1;
            }
        }
    } elsif($inmsg =~ /^STORE\ (.+?)\=(.*)/) {
        my ($ckey, $cval) = ($1, $2);
        return true unless($self->_requirePermission($cid, 'write'));
        $self->_localWrite($ckey, $cval);
        $self->{interclacksmessage} = $self->_keyversionMessage($ckey);
    } elsif($inmsg =~ /^SETANDSTORE\ (.+?)\=(.*)/) {
        my ($ckey, $cval) = ($1, $2);
        return true unless($self->_requirePermission($cid, 'write'));
        my %tmp = (
            sender => $cid,
            type => 'SETANDSTORE',
            name => $ckey,
            value => $cval,
        );
        push @{$self->{outbox}}, \%tmp;
        $self->_localWrite($ckey, $cval);
        $self->{interclacksmessage} = $self->_keyversionMessage($ckey, 'S');
    } elsif($inmsg =~ /^RETRIEVE\ (.+)/) {
        return true unless($self->_requirePermission($cid, 'read'));
        #$self->{clients}->{$cid}->{outbuffer} .= "SET ". $line->{name} . "=" . $line->{value} . "\r\n";
        my $ckey = $1;
        if(defined($self->{cache}->{$ckey}) && !$self->{cache}->{$ckey}->{deleted}) {
            $self->{clients}->{$cid}->{outbuffer} .= "RETRIEVED $ckey=" . $self->{cache}->{$ckey}->{data} . "\r\n";
            $self->{cache}->{$ckey}->{accesstime} = $now;
            $self->{savecache} = 1;
            $self->_announceAccess($ckey, $cid);
        } else {
            $self->{clients}->{$cid}->{outbuffer} .= "NOTRETRIEVED $ckey\r\n";
        }
        $self->{sendinterclacks} = 0;
    } elsif($inmsg =~ /^REMOVE\ (.+)/) {
        return true unless($self->_requirePermission($cid, 'write'));
        my $ckey = $1;
        $self->_localWrite($ckey, '', 1);
        $self->{interclacksmessage} = $self->_keyversionMessage($ckey);
    } elsif($inmsg =~ /^INCREMENT\ (.+)/) {
        return true unless($self->_requirePermission($cid, 'write'));
        my $ckey = $1;
        my $cval = 1;
        if($ckey =~ /(.+)\=(.+)/) {
            ($ckey, $cval) = ($1, $2);
            $cval = 0 + $cval;
        }

        $self->_localCount($ckey, $cval);
    } elsif($inmsg =~ /^DECREMENT\ (.+)/) {
        return true unless($self->_requirePermission($cid, 'write'));
        my $ckey = $1;
        my $cval = 1;
        if($ckey =~ /(.+)\=(.+)/) {
            ($ckey, $cval) = ($1, $2);
            $cval = 0 + $cval;
        }

        $self->_localCount($ckey, 0 - $cval);
    } elsif($inmsg =~ /^KEYLIST/) {
        return true unless($self->_requirePermission($cid, 'read'));
        $self->{clients}->{$cid}->{outbuffer} .= "KEYLISTSTART\r\n";
        foreach my $ckey (sort keys %{$self->{cache}}) {
            next if($self->{cache}->{$ckey}->{deleted});
            $self->{clients}->{$cid}->{outbuffer} .= "KEY $ckey\r\n";
        }
        $self->{clients}->{$cid}->{outbuffer} .= "KEYLISTEND\r\n";
        $self->{sendinterclacks} = 0;
    } elsif($inmsg =~ /^CLEARCACHE/) {
        return true unless $self->_requirePermission($cid, 'manage');
        $self->_clearCache($self->_newVersion(), $self->{serverid});
    } else {
        # "not handled in this sub"
        return false;
    }

    return true;
}

sub _handleMessageControl($self, $cid, $inmsg) {
    my $now = $self->_getTime();

    if($inmsg =~ /^LISTEN\ (.*)/) {
        return true unless($self->_requirePermission($cid, 'read'));
        $self->{clients}->{$cid}->{listening}->{$1} = 1;
        $self->{sendinterclacks} = 0;
    } elsif($inmsg =~ /^UNLISTEN\ (.*)/) {
        return true unless($self->_requirePermission($cid, 'read'));
        delete $self->{clients}->{$cid}->{listening}->{$1};
        $self->{sendinterclacks} = 0;
    } elsif($inmsg =~ /^MONITOR/) {
        return true unless($self->_requirePermission($cid, 'manage'));
        $self->{clients}->{$cid}->{mirror} = 1;
        $self->{sendinterclacks} = 0;
    } elsif($inmsg =~ /^UNMONITOR/) {
        return true unless($self->_requirePermission($cid, 'manage'));
        $self->{clients}->{$cid}->{mirror} = 0;
        $self->{sendinterclacks} = 0;
    } elsif($inmsg =~ /^QUIT/) {
        print STDERR "Client disconnected cleanly!\n";
        push @{$self->{toremove}}, $cid;
        $self->{sendinterclacks} = 0;
    } elsif($inmsg =~ /^TIMEOUT/ && $self->{clients}->{$cid}->{interclacks}) {
        return true unless($self->_requirePermission($cid, 'interclacks'));
        print STDERR "Ooops, didn't send timely PINGS through interclacks link!\n";
        push @{$self->{toremove}}, $cid;
        $self->{sendinterclacks} = 0;
    } elsif($inmsg =~ /^PING/) {
        $self->{clients}->{$cid}->{lastping} = $now;
        $self->{sendinterclacks} = 0;
    } elsif($inmsg =~ /^NOPING/) {
        # Disable PING check until next PING recieved
        $self->{clients}->{$cid}->{lastping} = 0;
        $self->{sendinterclacks} = 0;
    } elsif($inmsg =~ /^CLIENTLIST/) {
        return true unless($self->_requirePermission($cid, 'manage'));
        $self->{clients}->{$cid}->{outbuffer} .= "CLIENTLISTSTART\r\n";
        foreach my $lmccid (sort keys %{$self->{clients}}) {
            $self->{clients}->{$cid}->{outbuffer} .= "CLIENT CID=$lmccid;" .
                                                "HOST=" . $self->{clients}->{$lmccid}->{host} . ";" .
                                                "PORT=" . $self->{clients}->{$lmccid}->{port} . ";" .
                                                "CLIENTINFO=" . $self->{clients}->{$lmccid}->{clientinfo} . ";" .
                                                "OUTBUFFER_LENGTH=" . length($self->{clients}->{$lmccid}->{outbuffer}) . ";" .
                                                "INBUFFER_LENGTH=" . length($self->{clients}->{$lmccid}->{buffer}) . ";" .
                                                "INTERCLACKS=" . $self->{clients}->{$lmccid}->{interclacks} . ";" .
                                                "MONITOR=" . $self->{clients}->{$lmccid}->{mirror} . ";" .
                                                "LASTPING=" . $self->{clients}->{$lmccid}->{lastping} . ";" .
                                                "LASTINTERCLACKSPING=" . $self->{clients}->{$lmccid}->{lastinterclacksping} . ";" .
                                                "WRITEFAILTIME=" . $self->{clients}->{$lmccid}->{writefailtime} . ";" .
                                                "\r\n";
        }
        $self->{clients}->{$cid}->{outbuffer} .= "CLIENTLISTEND\r\n";
        $self->{sendinterclacks} = 0;
    } elsif($inmsg =~ /^CLIENTDISCONNECT\ (.+)/) {
        return true unless($self->_requirePermission($cid, 'manage'));
        my $lmccid = $1;
        if(defined($self->{clients}->{$lmccid})) {
            # Try to notify the client (may or may not work);
            $self->_evalsyswrite($self->{clients}->{$lmccid}->{socket}, "\r\nQUIT\r\n");
            push @{$self->{toremove}}, $lmccid;
        }
        $self->{sendinterclacks} = 0;
    } elsif($inmsg =~ /^FLUSH\ (.+)/) {
        my $retid = $1;
        $self->{clients}->{$cid}->{outbuffer} .= "FLUSHED $retid\r\n";
        $self->{sendinterclacks} = 0;
    } else {
        # "not handled in this sub"
        return false;
    }

    return true;
}


sub _handleMessageDirect($self, $cid, $inmsg) {
    if($inmsg =~ /^NOTIFY\ (.*)/) {
        return true unless($self->_requirePermission($cid, 'write'));
        my %tmp = (
            sender => $cid,
            type => 'NOTIFY',
            name => $1,
        );
        push @{$self->{outbox}}, \%tmp;
    } elsif($inmsg =~ /^SET\ (.+?)\=(.*)/) {
        return true unless($self->_requirePermission($cid, 'write'));
        my %tmp = (
            sender => $cid,
            type => 'SET',
            name => $1,
            value => $2,
        );
        push @{$self->{outbox}}, \%tmp;
    } else {
        # "not handled in this sub"
        return false;
    }

    return true;
}

1;
__END__

=head1 NAME

Net::Clacks::Server - server for CLACKS interprocess messaging

=head1 SYNOPSIS

  use Net::Clacks::Server;



=head1 DESCRIPTION

This implements the server for the CLACKS interprocess messaging protocol. It supports Interclacks mode,
for a master/client server architecture.

=head2 new

Create a new instance.

=head2 init

DEPRECATED: Initialize server instance (required before running). This is now a dummy function that will show a deprecation warning and return.
Initialization is now done automatically when calling run().

=head2 run

Run the server instance in it's own event loop. Only returns when server is shutdown.

=head2 runOnce

Run through the event loop once. This allows you to use your own programs event loop, and call runOnce a couple of times per second. It is a good idea to call runShutdown() to cleanly
disconnect clients before exiting your program. runOnce() returns a "work count" number, on which you *may* decide on how busy the server is and when to call runOnce() next.

=head2 runShutdown

Shuts down all connections. This is called automatically if you use run(), but not if you use runOnce()

=head1 IMPORTANT NOTE

Please make sure and read the documentations for L<Net::Clacks> as it contains important information
pertaining to upgrades and general changes!

=head1 AUTHOR

Rene Schickbauer, E<lt>cavac@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2008-2024 Rene Schickbauer

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself, either Perl version 5.10.0 or,
at your option, any later version of Perl 5 you may have available.

=cut
