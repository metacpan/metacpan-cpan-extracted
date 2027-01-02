package Net::SSH::Perl::Util::Hosts;
use strict;
use warnings;

use Net::SSH::Perl::Constants qw( :hosts );
use Net::SSH::Perl::Key;
use Crypt::Misc qw( encode_b64 decode_b64 );
use Crypt::Mac::HMAC qw( hmac );
use Socket;

use Carp qw( croak );

use constant SALT_LEN => 20;

# Get the hosts and the key from a line. Like ssh, don't complain about a
# line that doesn't have a key we can use. It might be a comment, or have
# a type that we don't support.
sub _hosts_and_key {
    my($line, $is_ssh1) = @_;
    my($hosts, @parts) = split ' ', $line;
    if ($is_ssh1) {
        my $numbers = join ' ', grep { defined && /^[0-9]+\z/ } @parts[0 .. 2];
        return unless $numbers =~ / .* /;
        return $hosts, Net::SSH::Perl::Key->new('RSA1', $numbers);
        }

    my($type, $data) = @parts;
    my $blob = defined $data && decode_b64($data) or return;
    # If the line is damaged, some of the blob isn't there
    my @fields = eval { unpack '(N/a)*', $blob };
    return unless @fields > 1 && $fields[0] eq $type
        && $blob eq pack '(N/a*)*', @fields;
    my $key = eval { Net::SSH::Perl::Key->new_from_blob($blob) } or return;
    return $hosts, $key;
    }

sub _check_host_in_hostfile {
    my($host, $port, $hostfile, $key) = @_;
    my $is_ssh1 = $key->isa('Net::SSH::Perl::Key::RSA1');

    if (defined $port && $port != 22) {
        $host = "[$host]:$port";
    }

    # ssh returns HOST_NEW if the host file can't be opened
    open my $fh, '<', $hostfile or return HOST_NEW;
    local($_, $/);
    $/ = "\n";
    my $status = HOST_NEW;
    HOST: while (<$fh>) {
        chomp;
        my ($hosts, $fkey) = _hosts_and_key($_, $is_ssh1) or next;

        my $checkhost = $host;

        ## Check for hashed entries
        if (index($hosts, '|') == 0) {
            if ($hosts !~ /^\|1\|(.+?)\|/) {
                warn qq{Cannot parse line $. of $hostfile\n};
                next;
            }
            my $salt = $1;

            my $rawsalt = decode_b64($salt);
            my $hash = encode_b64(hmac('SHA1',$rawsalt,$host));
            $checkhost = "|1|$salt|$hash";
        }

        for my $h (split /,/, $hosts) {
            if ($h eq $checkhost && ref $key eq ref $fkey) {
                $status = $key->equal($fkey) ? HOST_OK : HOST_CHANGED;
                last HOST
            }
        }
    }
    close $fh;
    $status;
}

# With $no_address, these don't look up the host's IP address, as for a
# host reached through a ProxyCommand
sub _all_keys_for_host {
    my($host, $port, $hostfile, $no_address) = @_;
    my $ip;
    if (!$no_address && $host =~ /[a-zA-Z]+/) {
        my $packed = inet_aton($host);
        $ip = inet_ntoa($packed) if $packed;
    }
    if (defined $port && $port != 22) {
        $host = "[$host]:$port";
        $ip = "[$ip]:$port" if $ip;
    }

    open my $fh, '<', $hostfile or return 0;
    local($_, $/);
    $/ = "\n";
    my @keys;
    while (<$fh>) {
        chomp;
        my ($hosts, $fkey) = _hosts_and_key($_) or next;
        my @hosts_to_check = ($host);
        push @hosts_to_check, $ip if $ip;

        foreach my $checkhost (@hosts_to_check) {
            ## Check for hashed entries
            if (index($hosts, '|') == 0) {
                if ($hosts !~ /^\|1\|(.+?)\|/) {
                    warn qq{Cannot parse line $. of $hostfile\n};
                    next
                }
                my $salt = $1;

                my $rawsalt = decode_b64($salt);
                my $hash = encode_b64(hmac('SHA1',$rawsalt,$host));
                $checkhost = "|1|$salt|$hash";
            }
            for my $h (split /,/, $hosts) {
                push @keys, $fkey if $h eq $checkhost;
            }
        }
    }
    close $fh;
    return wantarray ? @keys : \@keys
}

sub _add_host_to_hostfile {
    my($host, $port, $hostfile, $key, $hash_flag, $no_address) = @_;
    unless (-e $hostfile) {
        require File::Basename;
        my $dir = File::Basename::dirname($hostfile);
        unless (-d $dir) {
            require File::Path;
            File::Path::mkpath([ $dir ])
                or die "Can't create directory $dir: $!";
        }
    }

    my $ip;
    if (!$no_address && $host =~ /[a-zA-Z]+/) {
        my $packed = inet_aton($host);
        $ip = inet_ntoa($packed) if $packed;
        $ip = "[$ip]:$port" if $ip && defined $port && $port != 22;
    }
    $host = "[$host]:$port" if defined $port && $port != 22;

    my $data;
    open my $fh, '>>', $hostfile or croak "Can't write to $hostfile: $!";
    if ($hash_flag) {
        use Crypt::PRNG qw( random_bytes );
        my @entries = ($host);
        push @entries, $ip if $ip;
        foreach my $entry (@entries) {
            my $rawsalt = random_bytes(SALT_LEN);
            my $salt = encode_b64($rawsalt);
            my $hash = encode_b64(hmac('SHA1', $rawsalt, $entry));
            $data .= join(' ', "|1|$salt|$hash", $key->dump_public, "\n");
        }
    }
    else {
        $host = "$host,$ip" if $ip;
        $data = join(' ', $host, $key->dump_public, "\n");
    }
    print $fh $data;
    close $fh or croak "Can't close $hostfile: $!";
}

sub _remove_host_from_hostfile {
    my($host, $port, $hostfile, $key, $no_address) = @_;
    return unless -e $hostfile;

    my $ip;
    if (!$no_address && $host =~ /[a-zA-Z]+/) {
        my $packed = inet_aton($host);
        $ip = inet_ntoa($packed) if $packed;
        $ip = "[$ip]:$port" if $ip && defined $port && $port != 22;
    }
    $host = "[$host]:$port" if defined $port && $port != 22;

    open my $fh, '<', $hostfile or croak "Can't open $hostfile: $!";
    open my $fhw, '>', "$hostfile.new" or croak "Can't open $hostfile.new for writing: $!";

    LINE: while (<$fh>) {
        chomp;
        my ($hosts, $fkey) = _hosts_and_key($_);
        # keep it if we don't know what it is
        unless ($fkey) {
            print $fhw $_,"\n";
            next LINE;
        }

        my @hosts_to_check = ($host);
        push @hosts_to_check, $ip if $ip;

        foreach my $checkhost (@hosts_to_check) {
            ## Check for hashed entries
            if (index($hosts, '|') == 0) {
                if ($hosts !~ /^\|1\|(.+?)\|/) {
                    warn qq{Cannot parse line $. of $hostfile\n};
                    next;
                }
                my $salt = $1;

                my $rawsalt = decode_b64($salt);
                my $hash = encode_b64(hmac('SHA1',$rawsalt,$checkhost));
                $checkhost = "|1|$salt|$hash";
            }

            for my $h (split /,/, $hosts) {
                if ($h eq $checkhost && $key->equal($fkey)) {
                    next LINE;
                }
            }
        }
        print $fhw $_,"\n";
    }
    close $fhw or croak "Can't close $hostfile.new: $!";
    close $fh or croak "Can't close $hostfile: $!";
    rename "$hostfile.new", $hostfile;
}

1;
