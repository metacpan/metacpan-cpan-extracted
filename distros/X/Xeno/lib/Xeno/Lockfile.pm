use v5.40;
use experimental qw[class builtin];
class Xeno::Lockfile v0.0.3 {
    use Digest::SHA qw[sha256_hex];
    use Xeno::ABI;
    use Xeno::Probe;
    use Xeno::Recipe;
    use Xeno::Spec;
    use Xeno::Util;
    use Xeno::Version;
    use Xeno::Version::Constraint;
    #
    field $schema_version : param : reader = 1;
    field $requests : param = [];
    field $entries  : param = {};
    #
    ADJUST {
        die "Unsupported lockfile schema_version '$schema_version'\n"
            unless defined $schema_version && $schema_version =~ /\A\d+\z/ && $schema_version >= 1;
        die "Lockfile 'requests' must be an ARRAY ref\n" unless ref($requests) eq 'ARRAY';
        die "Lockfile 'entries' must be a HASH ref\n"    unless ref($entries) eq 'HASH';
        $requests = [ map { ref($_) eq 'HASH' ? {%$_} : $_ } $requests->@* ];
        $entries  = {
            map {
                my $v = $entries->{$_};
                die "Lockfile entry '$_' must be a HASH ref\n" unless ref($v) eq 'HASH';
                $_ => {%$v}
            } keys $entries->%*
        };
    }

    sub entry_key ( $class, $name, $role, $abi_key ) {
        return "$role:$abi_key:$name";
    }

    method requests () {
        map { ref($_) eq 'HASH' ? {%$_} : $_ } $requests->@*;
    }

    method entries () {
        +{ map { $_ => { $entries->{$_}->%* } } keys $entries->%* };
    }

    method entry ($key) {
        return exists $entries->{$key} ? { $entries->{$key}->%* } : undef;
    }

    method all_digests ( $abi_filter = undef ) {
        my $want_ak = $abi_filter isa Xeno::ABI ? $abi_filter->abi_key : $abi_filter;
        my @digests;
        for my $ek ( sort keys $entries->%* ) {
            my $e = $entries->{$ek};
            next unless defined $e->{digest} && $e->{digest} ne '';
            if ( defined $want_ak ) {
                next unless ( $e->{abi_key} // '' ) eq $want_ak || ( $e->{abi_key} // '' ) eq 'noarch';
            }
            push @digests, $e->{digest};
        }
        return Xeno::Util::dedup_first(@digests);
    }

    sub from_plan ( $class, $plan ) {
        die "from_plan() expects a Xeno::Resolver plan hashref\n"
            unless ref($plan) eq 'HASH' && ref( $plan->{nodes} ) eq 'HASH' && ref( $plan->{order} ) eq 'ARRAY';
        my $target_abi_key = defined $plan->{target_abi} ? $plan->{target_abi}->abi_key : undef;
        my @reqs           = map { { spec => "$_", abi_key => $target_abi_key } } ( $plan->{requests} // [] )->@*;
        my %node_to_ekey;
        for my $nk ( $plan->{order}->@* ) {
            my $n = $plan->{nodes}{$nk};
            $node_to_ekey{$nk} = $class->entry_key( $n->{name}, $n->{role}, $n->{abi_key} );
        }
        my %lock_entries;
        for my $nk ( $plan->{order}->@* ) {
            my $n         = $plan->{nodes}{$nk};
            my $ek        = $node_to_ekey{$nk};
            my $r         = $n->{receipt};
            my $digest    = $n->{digest}    // ( defined($r) ? $r->digest    : undef );
            my $rhash     = $n->{xeno_hash} // ( defined($r) ? $r->xeno_hash : undef );
            my $commit    = defined($r)                                       ? $r->commit  : undef;
            my $ver       = ( $n->{action} eq 'reuse_system' && defined($r) ) ? $r->version : $n->{version};
            my $sources   = $n->{sources} // [];
            my $opts      = $n->{options} // ( defined($r) ? $r->options : {} );
            my @dep_ekeys = map { $node_to_ekey{ $_->{key} } // () } ( $n->{edges} // [] )->@*;
            my @priv_keys = map { $node_to_ekey{ $_->{key} } // () } grep { $_->{private} } ( $n->{edges} // [] )->@*;
            my @dep_digs  = ( $n->{dep_digests} // [] )->@*;
            $lock_entries{$ek} = {
                name               => $n->{name},
                role               => $n->{role},
                abi_key            => $n->{abi_key},
                kind               => $n->{kind},
                version            => $ver,
                provider           => $n->{provider},
                action             => $n->{action},
                digest             => $digest,
                xeno_hash          => $rhash,
                commit             => $commit,
                options            => { $opts->%* },
                sources            => [ map { ref($_) eq 'HASH' ? {%$_} : $_ } @$sources ],
                default_components => [ ( $n->{default_components} // [] )->@* ],
                ( @priv_keys ? ( private_dependencies => \@priv_keys ) : () ),
                dependencies => \@dep_ekeys,
                dep_digests  => \@dep_digs
            };
        }
        return $class->new( schema_version => 1, requests => \@reqs, entries => \%lock_entries );
    }

    method merge ( $other, %opts ) {
        die "merge() expects a Xeno::Lockfile instance\n" unless $other isa Xeno::Lockfile;
        my $overwrite = $opts{overwrite} // false;
        my %seen_req;
        my @merged_reqs;
        for my $r ( $requests->@*, $other->requests ) {
            my $sig = ref($r) eq 'HASH' ? ( ( $r->{spec} // '' ) . "\0" . ( $r->{abi_key} // '' ) ) : "$r\0";
            next if $seen_req{$sig}++;
            push @merged_reqs, ref($r) eq 'HASH' ? {%$r} : $r;
        }
        my %merged_entries = map { $_ => { $entries->{$_}->%* } } keys $entries->%*;
        my $other_entries  = $other->entries;
        for my $ek ( sort keys %$other_entries ) {
            my $oe = $other_entries->{$ek};
            if ( exists $merged_entries{$ek} ) {
                my $ce = $merged_entries{$ek};
                my $same
                    = ( ( $ce->{digest} // '' ) eq ( $oe->{digest} // '' ) ) &&
                    ( ( $ce->{version} // '' ) eq ( $oe->{version} // '' ) ) &&
                    ( ( $ce->{xeno_hash} // '' ) eq ( $oe->{xeno_hash} // '' ) );
                if ( !$same && !$overwrite ) {
                    die "Lockfile merge conflict for '$ek': " .
                        "existing ($ce->{version} / " .
                        ( $ce->{digest} // 'undef' ) . ") vs " .
                        "incoming ($oe->{version} / " .
                        ( $oe->{digest} // 'undef' ) . ")\n";
                }
                $merged_entries{$ek} = {%$oe} if $overwrite;
            }
            else {
                $merged_entries{$ek} = {%$oe};
            }
        }
        return __CLASS__->new( schema_version => $schema_version, requests => \@merged_reqs, entries => \%merged_entries );
    }

    method verify ( $resolver, %opts ) {
        my $strict = exists $opts{strict} ? $opts{strict} : true;
        my @warnings;
        for my $ek ( sort keys $entries->%* ) {
            my $e    = $entries->{$ek};
            my $prov = $e->{provider} // 'xeno';
            if ( defined $e->{xeno_hash} && $e->{xeno_hash} ne '' && ( $prov eq 'xeno' || $prov eq 'dist' ) ) {
                my $rpath = $resolver->_find_xenofile( $e->{name}, $prov );
                if ( !defined $rpath ) {
                    my $msg = "Lockfile verification failed for '$e->{name}': xenofile file not found";
                    die "$msg\n" if $strict;
                    push @warnings, $msg;
                    next;
                }
                my $xenofile    = Xeno::Recipe->load_file($rpath);
                my $actual_hash = $xenofile->xeno_hash // sha256_hex( Xeno::Util::read_bytes($rpath) );
                if ( $actual_hash ne $e->{xeno_hash} ) {
                    my $abi
                        = ( defined( $e->{abi_key} ) && $e->{abi_key} ne '' && $e->{abi_key} ne 'noarch' ) ?
                        ( eval { Xeno::ABI->parse( $e->{abi_key} ) } // $resolver->target_abi ) :
                        ( ( ( $e->{role} // 'target' ) eq 'tool' ) ? $resolver->host_abi : $resolver->target_abi );
                    my $eval_res = eval {
                        $xenofile->evaluate( $abi, host_abi => $resolver->host_abi, version => $e->{version}, options => $e->{options} // {} );
                    };
                    if ( ref($eval_res) eq 'HASH' && defined $eval_res->{xeno_hash} ) {
                        $actual_hash = $eval_res->{xeno_hash};
                    }
                    elsif ($@) {
                        my $msg = "Lockfile verification failed for '$e->{name}': $@";
                        chomp $msg;
                        die "$msg\n" if $strict;
                        push @warnings, $msg;
                        next;
                    }
                }
                if ( $actual_hash ne $e->{xeno_hash} ) {
                    my $msg = "Lockfile verification failed for '$e->{name}': xeno_hash mismatch " .
                        "(expected $e->{xeno_hash}, got $actual_hash). Pass --no-strict to bypass";
                    die "$msg\n" if $strict;
                    push @warnings, $msg;
                }
            }
        }
        return \@warnings;
    }

    method _entry_matches_target ( $e, $target_abi, $host_abi ) {
        my $ak = $e->{abi_key} // '';
        return true if $ak eq 'noarch';
        if ( ( $e->{role} // 'target' ) eq 'tool' ) {
            return $ak eq $host_abi->abi_key('binary');
        }
        return $ak eq $target_abi->abi_key( $e->{kind} // 'library' );
    }

    method to_plan ( $resolver, %opts ) {
        my $strict        = exists $opts{strict} ? $opts{strict} : true;
        my $target_abi    = $opts{target_abi} // $resolver->target_abi;
        my $host_abi      = $opts{host_abi}   // $resolver->host_abi;
        my $store         = $resolver->store;
        my $warnings      = $self->verify( $resolver, strict => $strict );
        my $target_lib_ak = $target_abi->abi_key('library');
        my @matching_reqs = grep { ref($_) eq 'HASH' ? ( !defined( $_->{abi_key} ) || $_->{abi_key} eq $target_lib_ak ) : true } $requests->@*;
        my @root_specs    = map {
            my $s = ref($_) eq 'HASH' ? $_->{spec} : $_;
            $s isa Xeno::Spec ? $s : Xeno::Spec->parse($s);
        } @matching_reqs;
        my %active_entries;
        for my $ek ( keys $entries->%* ) {
            my $e = $entries->{$ek};
            next unless $self->_entry_matches_target( $e, $target_abi, $host_abi );
            $active_entries{$ek} = $e;
        }
        my ( %seen, @order );
        my $visit;
        $visit = sub ($ek) {
            return if $seen{$ek}++;
            my $e = $active_entries{$ek} // die "Missing locked entry '$ek' for target '$target_abi'\n";
            for my $dep_ek ( ( $e->{dependencies} // [] )->@* ) {
                $visit->($dep_ek);
            }
            push @order, $ek;
        };
        $visit->($_) for sort keys %active_entries;
        my %nodes;
        for my $ek (@order) {
            my $e        = $active_entries{$ek};
            my $role     = $e->{role} // 'target';
            my $abi      = $role eq 'tool' ? $host_abi : $target_abi;
            my $prov     = $e->{provider} // 'xeno';
            my $spec_ver = $e->{version};
            if ( ( $e->{action} // '' ) eq 'reuse_system' && defined $spec_ver && $spec_ver ne '' ) {
                my $norm = Xeno::Version->normalize_distro($spec_ver) // $spec_ver;
                $spec_ver = eval { Xeno::Version::Constraint->parse($norm); $norm } // undef;
            }
            my %priv_map = map { $_ => true } ( $e->{private_dependencies} // [] )->@*;
            my $node     = {
                key                => $ek,
                name               => $e->{name},
                role               => $role,
                abi                => $abi,
                abi_key            => $e->{abi_key},
                kind               => $e->{kind} // 'library',
                version            => $e->{version},
                provider           => $prov,
                digest             => $e->{digest},
                xeno_hash          => $e->{xeno_hash},
                default_components => [ ( $e->{default_components}                             // [] )->@* ],
                options            => { ( $e->{options}                                        // {} )->%* },
                sources            => [ map { ref($_) eq 'HASH' ? {%$_} : $_ } ( $e->{sources} // [] )->@* ],
                dep_digests        => [ ( $e->{dep_digests}                                    // [] )->@* ],
                edges              => [
                    map {
                        my $de = $active_entries{$_};
                        { key => $_, role => ( $de->{role} // 'target' ), optional => false, private => ( $priv_map{$_} ? true : false ) }
                    } ( $e->{dependencies} // [] )->@*
                ],
                spec => Xeno::Spec->new(
                    provider => ( ( $prov eq 'xeno' || $prov eq 'dist' ) ? undef : $prov ),
                    name     => $e->{name},
                    version  => $spec_ver,
                    options  => $e->{options} // {}
                )
            };
            if ( ( $e->{action} // '' ) eq 'reuse_system' ) {
                my $probe   = $resolver->_make_probe($abi);
                my $receipt = $probe->probe( $node->{spec}, kind => $node->{kind}, allow_unverified_options => true );
                die "Locked system package '$e->{name}\@" . ( $e->{version} // '?' ) . "' is not available on this host\n" unless defined $receipt;
                $node->{action}  = 'reuse_system';
                $node->{receipt} = $receipt;
            }
            elsif ( defined $e->{digest} && $e->{digest} ne '' ) {
                my $slot = $store->slot_dir( name => $e->{name}, version => $e->{version}, abi_key => $e->{abi_key}, digest => $e->{digest} );
                $node->{slot} = $slot;
                if ( $store->has_slot($slot) ) {
                    $node->{action}  = 'reuse_store';
                    $node->{receipt} = $store->load_receipt($slot);
                }
                elsif ( $prov eq 'xeno' || $prov eq 'dist' ) {
                    my $rpath = $resolver->_find_xenofile( $e->{name}, $prov )
                        // die "Cannot build locked package '$e->{name}': xenofile not found\n";
                    my $xenofile = Xeno::Recipe->load_file($rpath);
                    my $eval     = $xenofile->evaluate( $abi, host_abi => $host_abi, version => $e->{version}, options => $e->{options} // {} );
                    $node->{action}     = 'build';
                    $node->{xenofile}   = $xenofile;
                    $node->{evaluation} = $eval;
                }
                else {
                    $node->{action} = 'provider_install';
                }
            }
            else {
                $node->{action} = $e->{action} // 'provider_install';
            }
            $nodes{$ek} = $node;
        }
        my @root_keys;
        for my $rs (@root_specs) {
            my $rk;
            for my $ek (@order) {
                my $n = $nodes{$ek};
                if ( $n->{role} eq 'target' && $n->{name} eq $rs->name ) {
                    $rk = $ek;
                    last;
                }
            }
            push @root_keys, $rk if defined $rk;
        }
        return {
            requests   => \@root_specs,
            roots      => \@root_keys,
            target_abi => $target_abi,
            host_abi   => $host_abi,
            nodes      => \%nodes,
            order      => \@order,
            link_order => [ reverse @order ],
            warnings   => $warnings
        };
    }

    method to_hash () {
        return {
            schema_version => int($schema_version),
            requests       => [ map { ref($_) eq 'HASH' ? {%$_} : $_ } $requests->@* ],
            entries        => $self->entries
        };
    }

    method to_json (%opts) {
        Xeno::Util::encode_json( $self->to_hash, pretty => $opts{pretty} // true, utf8 => true );
    }

    sub from_hash ( $class, $hash ) {
        die "Lockfile data must be a HASH ref\n" unless ref($hash) eq 'HASH';
        $class->new( $hash->%* );
    }

    sub from_json ( $class, $json_bytes ) {
        $class->from_hash( Xeno::Util::decode_json( $json_bytes, utf8 => true ) );
    }

    method write_file ($path) {
        Xeno::Util::write_bytes( $path, $self->to_json( pretty => true ) );
    }

    sub read_file ( $class, $path ) {
        $class->from_json( Xeno::Util::read_bytes($path) );
    }
};
#
1;
