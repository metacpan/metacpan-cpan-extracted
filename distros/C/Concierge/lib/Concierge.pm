package Concierge v0.15.2;
use v5.36;

our $VERSION = 'v0.15.2';

# ABSTRACT: Extensible service layer that manages the relationship between an application and its users

use Carp qw<carp croak>;
use JSON::PP qw< encode_json decode_json >;
use File::Spec;
use DBI;
use Params::Filter qw< make_filter >;

# === COMPONENT MODULES ===
use Concierge::Desk::User;
use Concierge::Desk::Component;
use Concierge::Auth;
use Concierge::Sessions;
use Concierge::Users;

# Filename of Concierge's own SQLite store (user_keys + administrators),
# resolved against the desk directory. Shared with Concierge::Desk::Setup,
# which creates it at build time.
our $CONCIERGE_DB_FILENAME = 'concierge.db';

# === PARAMETER FILTERS ===
# Shared filters for secure data segregation

# Auth filter - ONLY credentials (user_id + password)
our $auth_data_filter = make_filter(
    [qw(user_id password)],                   # required credentials
    [],                                        # accepted - nothing else
    [],                                        # excluded - not needed
);

# User data filter - everything EXCEPT credentials
# Handles both minimal input (user_id, moniker) and
# rich input (user_id, moniker, email, phone, bio, etc.)
our $user_data_filter = make_filter(
    [qw(user_id moniker)],                    # required minimum
    ['*'],                                    # accept ALL other fields, except:
    [qw(password confirm_password)],          # excluded - security boundary
);

# Session data filter - for populating session with initial data
# Accepts user_id (required for new_session) plus any session fields
# Excludes credentials (never stored in session data)
our $session_data_filter = make_filter(
    [qw(user_id)],                            # required for new_session
    ['*'],                                    # accept all other fields, except:
    [qw(password confirm_password)],          # excluded - security boundary
);

# User update filter - for updating existing user records
# No required fields (user_id passed separately as parameter)
# Excludes user_id (identity field), password (use reset_password instead)
our $user_update_filter = make_filter(
    [],                                       # no required fields
    ['*'],                                    # accept all fields, except:
    [qw(user_id password confirm_password)],  # excluded - never in updates
);

sub new_concierge {
    my ($class) = @_;
	bless {}, $class;
}

# =============================================================================
# DESK MANAGEMENT - Opening existing desks
# =============================================================================

sub open_desk ($class, $desk_location) {
	croak "Desk not found: *$desk_location*" unless -d $desk_location;
	my $concierge	= Concierge->new_concierge(); 	# minimal object
	$concierge->{desk_location} = $desk_location;

	# Instantiate the concierge from config stored in Concierge's config file
    my $concierge_conf_file	= File::Spec->catfile($desk_location, 'concierge.conf');

    # Read entire file (pretty JSON spans multiple lines)
    my ($fh,$json,$concierge_config);
    {
    	local $/;
    	open $fh, "<", $concierge_conf_file
    		and
    	$json = <$fh>
    		and
    	close $fh
    		or return { success => 0, message => "Error closing session file: $!" };
    }
    unless (defined $json) {
        return { success => 0, message => "Config file is empty" };
    }
    eval {
        $concierge_config = decode_json($json);
    };
    if ($@) {
        return { success => 0, message => "Invalid JSON in config file: $@" };
    }

	# Instantiate sessions manager from $concierge_config
	$concierge->{sessions}	= Concierge::Sessions->new(
		storage_dir	=> $concierge_config->{sessions_dir} || $concierge_config->{storage_dir},
		backend_class	=> $concierge_config->{sessions_backend},
	);

	# Concierge's own small SQLite store (user_keys + administrators).
	# A desk built before this store existed will have the old
	# user_keys.json but no concierge.db -- that desk must be rebuilt
	# rather than migrated in place, same as the v0.5 Auth upgrade below.
	my $legacy_user_keys_file = File::Spec->catfile($desk_location, 'user_keys.json');
	my $concierge_db_file = File::Spec->catfile($desk_location, $CONCIERGE_DB_FILENAME);
	if (-e $legacy_user_keys_file && !-e $concierge_db_file) {
		croak
			"This desk must be built again to work with v0.14+ of Concierge, "
			. "which moved the user_keys mapping (and the new administrator "
			. "tier) from user_keys.json into a SQLite store ($CONCIERGE_DB_FILENAME). "
			. "Building the desk with the same original configuration will "
			. "recreate session and credential storage; the old user_keys.json "
			. "is no longer read and can be deleted once the desk is rebuilt.";
	}

	$concierge->{db} = DBI->connect("dbi:SQLite:dbname=$concierge_db_file", "", "", {
		RaiseError => 0,
		AutoCommit => 1,
		sqlite_busy_timeout => 5000,  # wait up to 5s for another worker's
		                              # write lock instead of failing the
		                              # request immediately
	});
	unless ($concierge->{db}) {
		return { success => 0, message => "Cannot open concierge store '$concierge_db_file': " . DBI->errstr };
	}
	my $schema_ok = $concierge->{db}->do(q{
			CREATE TABLE IF NOT EXISTS user_keys (
				user_key   TEXT PRIMARY KEY,
				user_id    TEXT NOT NULL,
				session_id TEXT NOT NULL
			)
		})
		&& $concierge->{db}->do(q{ CREATE INDEX IF NOT EXISTS idx_user_keys_user_id ON user_keys (user_id) })
		&& $concierge->{db}->do(q{ CREATE INDEX IF NOT EXISTS idx_user_keys_session_id ON user_keys (session_id) })
		&& $concierge->{db}->do(q{
			CREATE TABLE IF NOT EXISTS administrators (
				user_id    TEXT PRIMARY KEY,
				granted_by TEXT,
				granted_at INTEGER
			)
		});
	unless ($schema_ok) {
		return { success => 0, message => "Cannot initialize concierge store schema: " . $concierge->{db}->errstr };
	}

	# Cleanup expired sessions and synchronize user_keys mapping
	my @warnings;
	my $cleanup_result = $concierge->{sessions}->cleanup_sessions();
	# Returns: { success => 1, deleted_count => N, active => [session_ids...] }

	if ($cleanup_result->{success} && $cleanup_result->{active}) {
		my @active = @{$cleanup_result->{active}};
		if (@active) {
			my $placeholders = join(',', ('?') x @active);
			my $ok = $concierge->{db}->do(
				"DELETE FROM user_keys WHERE session_id NOT IN ($placeholders)",
				undef, @active,
			);
			push @warnings, "user_keys cleanup-sync: " . $concierge->{db}->errstr
				unless $ok;
		} else {
			my $ok = $concierge->{db}->do("DELETE FROM user_keys");
			push @warnings, "user_keys cleanup-sync: " . $concierge->{db}->errstr
				unless $ok;
		}
	}

	# Instantiate users and auth from $concierge_config
	$concierge->{users}	= Concierge::Users->new( $concierge_config->{users_config_file} );

	unless ($concierge_config->{auth_backend}) {
		croak
			"This desk must be built again to work with v0.5+ of Concierge::Auth, "
			. "now shipping with Concierge v0.9+. Building the desk with the same "
			. "original configuration will archive existing user data, but delete "
			. "session and any credential storage, and will automatically install "
			. "the default built-in ID-password authentication system. See the "
			. "POD for how to use an alternative approach to user authentication.";
	}

	$concierge->{auth} = Concierge::Auth->new(
		backend_class	=> $concierge_config->{auth_backend},
		%{ $concierge_config->{auth_args} || {} },
	);

	# Load any additional components declared in concierge.conf's
	# 'components' block (populated at build time by build_desk() -- see
	# Concierge::Desk::Setup). Unlike sessions/auth/users above, this is a
	# generic loop: each component's class is require()d and constructed
	# with the payload build_desk() persisted for it. A required
	# component's new() failure is an uncaught exception -- a desk must
	# never open half-instantiated. An optional component's new() failure
	# is substituted with a Concierge::Desk::UnavailableComponent stand-in
	# instead, and recorded in this open_desk() call's own @warnings so the
	# app can notice it immediately rather than only on first use. See
	# Concierge::Desk::Component for the full contract.
	#
	# 'accessor_name' lets a component be declared under one name
	# (components.$name, used in concierge.conf and build-time messages)
	# but reached under another: $concierge->{$accessor_name} /
	# $concierge->$accessor_name. Defaults to $name when absent.
	# build_desk() has already guaranteed this resolves to a unique slot.
	#
	# 'retry_attempts' counts *retries*, not total attempts: default 0
	# means try once and stop, same as before this feature existed;
	# retry_attempts => 1 means one retry, i.e. try up to twice. Total
	# attempts is always 1 + retry_attempts. 'retry_delay' (seconds
	# between attempts, default 0) applies the same way. Both apply only
	# to the open-time attempt(s) below -- never to tier 3 first-use. See
	# Concierge::Desk::Component/PROBING for why a mid-process retry would
	# stall every current user, not just the caller that triggered it.
	#
	# 'min_version' is enforced by the shared build_component()/
	# probe_component() helpers below (and again, independently, at build
	# time -- see Concierge::Desk::Setup). 'revalidate_after' is not acted
	# on here at all -- it's simply forwarded into the UnavailableComponent/
	# DeferredComponent stand-in, which does its own lazy, on-access check.
	#
	# A 'defer' entry (always also 'optional' -- enforced at build time)
	# skips the real new($payload) call here entirely. Instead, its class
	# is still require()d eagerly (catching a missing/broken module
	# immediately, at open_desk() time, rather than deferring even that
	# far) and revalidated via the same probe_component() helper used at
	# build time's tier 1b. A passing probe installs a
	# Concierge::Desk::DeferredComponent stand-in, which defers the real,
	# potentially expensive new($payload) call until first actual use. A
	# failing probe resolves immediately to UnavailableComponent, exactly
	# like any other optional component failure. See
	# Concierge::Desk::Component/PROBING for the full tier model.
	my %components_config;
	for my $name (keys %{ $concierge_config->{components} // {} }) {
		my $entry = $concierge_config->{components}{$name};
		my $display_name    = $entry->{accessor_name} // $name;
		my $total_attempts  = 1 + ($entry->{retry_attempts} || 0);
		my $retry_delay     = $entry->{retry_delay} // 0;
		my $comp;
		if ($entry->{defer}) {
			(my $file = $entry->{class}) =~ s{::}{/}g;
			require "$file.pm";

			my $probe;
			for my $attempt (1 .. $total_attempts) {
				$probe = Concierge::Desk::Component::probe_component(
					$entry->{class}, $entry->{payload}, $entry->{min_version},
				);
				last if $probe->{success} || $attempt == $total_attempts;
				sleep($retry_delay) if $retry_delay;
			}

			if ($probe->{success}) {
				require Concierge::Desk::DeferredComponent;
				$comp = Concierge::Desk::DeferredComponent->new(
					name => $display_name, class => $entry->{class}, payload => $entry->{payload},
					min_version => $entry->{min_version}, revalidate_after => $entry->{revalidate_after},
				);
			} else {
				require Concierge::Desk::UnavailableComponent;
				$comp = Concierge::Desk::UnavailableComponent->new(
					name => $display_name, reason => $probe->{message},
					class => $entry->{class}, payload => $entry->{payload},
					min_version => $entry->{min_version}, revalidate_after => $entry->{revalidate_after},
				);
				push @warnings, "Component '$display_name' unavailable: $probe->{message}";
			}
		}
		else {
			my $result;
			for my $attempt (1 .. $total_attempts) {
				$result = Concierge::Desk::Component::build_component(
					$entry->{class}, $entry->{payload}, $entry->{min_version},
				);
				last if $result->{success} || $attempt == $total_attempts;
				sleep($retry_delay) if $retry_delay;
			}
			if ($result->{success}) {
				$comp = $result->{component};
			}
			elsif ($entry->{optional}) {
				require Concierge::Desk::UnavailableComponent;
				$comp = Concierge::Desk::UnavailableComponent->new(
					name => $display_name, reason => $result->{message},
					class => $entry->{class}, payload => $entry->{payload},
					min_version => $entry->{min_version}, revalidate_after => $entry->{revalidate_after},
				);
				push @warnings, "Component '$display_name' unavailable: $result->{message}";
			}
			else {
				croak "Failed to load required component '$display_name' ($entry->{class}): $result->{message}";
			}
		}
		$concierge->{$display_name} = $comp;
		unless ($concierge->can($display_name)) {
			no strict 'refs';
			*{"Concierge::$display_name"} = sub { $_[0]->{$display_name} };
		}

		# Retained for list_components() (see below) -- a deliberate
		# whitelist, not a copy of $entry. 'payload' is never included
		# here: it's whatever the component's own setup() chose to
		# persist, which may include credentials or connection details
		# the component never intended for anyone but itself to see.
		# Storage-path config ('dir') is left out too, as pure filesystem
		# recon with no purpose this feature needs.
		$components_config{$display_name} = {
			class    => $entry->{class},
			optional => $entry->{optional} ? 1 : 0,
			defer    => $entry->{defer}    ? 1 : 0,
			(defined $entry->{accessor_name}    ? (accessor_name    => $entry->{accessor_name})    : ()),
			(defined $entry->{retry_attempts}   ? (retry_attempts   => $entry->{retry_attempts})   : ()),
			(defined $entry->{retry_delay}      ? (retry_delay      => $entry->{retry_delay})      : ()),
			(defined $entry->{min_version}      ? (min_version      => $entry->{min_version})      : ()),
			(defined $entry->{revalidate_after} ? (revalidate_after => $entry->{revalidate_after}) : ()),
		};
	}

	# Retained for list_components() -- same whitelist principle as
	# above: only the backend *class names*, never 'auth_args' (which may
	# carry backend-specific credentials, e.g. an LDAP bind password).
	$concierge->{_core_backends} = {
		auth     => $concierge_config->{auth_backend},
		sessions => $concierge_config->{sessions_backend},
		users    => $concierge_config->{users_backend},
	};
	$concierge->{_components_config} = \%components_config;

	return {
		success => 1, message => 'Welcome!', concierge => $concierge,
		(@warnings ? (warnings => \@warnings) : ()),
	};
}

sub sessions {
	$_[0]->{sessions};
}
sub users {
	$_[0]->{users};
}
sub auth {
	$_[0]->{auth};
}

# =============================================================================
# CONCIERGE STATE MANAGEMENT
# =============================================================================

# =============================================================================
# USER_KEYS STORE - Internal SQLite-backed helpers
# =============================================================================
# user_key => {user_id, session_id} mapping, used by restore_user() to
# reconstruct a User object from a cookie value. Stored in $self->{db}
# (concierge.db) rather than in memory, so every worker process always
# sees the latest committed state -- no reload-on-access step needed,
# and no process-local cache to go stale across workers.

sub _user_key_store ($self, $user_key, $user_id, $session_id) {
    my $sth = $self->{db}->prepare(
        'INSERT OR REPLACE INTO user_keys (user_key, user_id, session_id) VALUES (?, ?, ?)'
    );
    return { success => 0, message => "Failed to prepare user_key insert: " . $self->{db}->errstr }
        unless $sth;
    $sth->execute($user_key, $user_id, $session_id)
        or return { success => 0, message => "Failed to store user_key: " . $sth->errstr };
    return { success => 1 };
}

sub _user_key_lookup ($self, $user_key) {
    my $sth = $self->{db}->prepare(
        'SELECT user_id, session_id FROM user_keys WHERE user_key = ?'
    );
    return undef unless $sth;
    $sth->execute($user_key) or return undef;
    return $sth->fetchrow_hashref;  # undef if not found
}

sub _user_key_remove ($self, $user_key) {
    my $sth = $self->{db}->prepare('DELETE FROM user_keys WHERE user_key = ?');
    return { success => 0, message => "Failed to prepare user_key delete: " . $self->{db}->errstr }
        unless $sth;
    $sth->execute($user_key)
        or return { success => 0, message => "Failed to remove user_key: " . $sth->errstr };
    return { success => 1 };
}

# Find the user_key row for a given session_id (logout_user's lookup).
sub _user_key_find_by_session_id ($self, $session_id) {
    my $sth = $self->{db}->prepare(
        'SELECT user_key, user_id FROM user_keys WHERE session_id = ? LIMIT 1'
    );
    return undef unless $sth;
    $sth->execute($session_id) or return undef;
    return $sth->fetchrow_hashref;  # undef if not found
}

# Find the user_key row for a given user_id (remove_user's lookup).
sub _user_key_find_by_user_id ($self, $user_id) {
    my $sth = $self->{db}->prepare(
        'SELECT user_key, session_id FROM user_keys WHERE user_id = ? LIMIT 1'
    );
    return undef unless $sth;
    $sth->execute($user_id) or return undef;
    return $sth->fetchrow_hashref;  # undef if not found
}

# List every user_key row -- backing method for the gated list_user_keys().
sub _user_key_list_all ($self) {
    my $rows = $self->{db}->selectall_arrayref(
        'SELECT user_key, user_id, session_id FROM user_keys', { Slice => {} }
    );
    return $rows // [];
}

# =============================================================================
# ADMINISTRATOR TIER - Internal SQLite-backed helpers
# =============================================================================
# A Concierge-owned privilege tier, separate from Users' app-configurable
# access_level field: "can this logged-in user see/operate on Concierge's
# own internal state" (user_keys, and whatever else needs it later), not
# "what does this app's business logic call this person." Always checked
# live against the administrators table, never trusted from a cached
# User-object snapshot, since privilege can be revoked mid-session.

sub _is_administrator ($self, $user_id) {
    return 0 unless defined $user_id && length $user_id;
    my ($found) = $self->{db}->selectrow_array(
        'SELECT 1 FROM administrators WHERE user_id = ?', undef, $user_id
    );
    return $found ? 1 : 0;
}

sub _administrator_count ($self) {
    my ($count) = $self->{db}->selectrow_array('SELECT COUNT(*) FROM administrators');
    return $count // 0;
}

# Shared gate for every administrator-only operation below: the $user
# object must be logged in, its session must still be live right now
# (get_session_data returns undef otherwise -- see Concierge::Desk::User),
# and its user_id must currently appear in the administrators table.
# Never trusts $user->is_administrator's construction-time snapshot.
sub _require_live_administrator ($self, $user) {
    return 0 unless $user && $user->is_logged_in;
    return 0 unless defined $user->get_session_data;
    return $self->_is_administrator($user->user_id);
}


# =============================================================================
# USER MANAGEMENT AND AUTHENTICATION
# =============================================================================

# Add user: register in Users, set password in Auth
sub add_user ($self, $user_input) {
    # Single input hashref handles both minimal and rich input:
    # Minimal: { user_id => '...', moniker => '...', password => '...' }
    # Rich:    { user_id => '...', moniker => '...', email => '...',
    #            phone => '...', bio => '...', password => '...' }

    return { success => 0, message => 'user_input must be a hash reference' }
        unless ref $user_input eq 'HASH';

    # Filter for Users - gets everything EXCEPT password
    my $user_data = $user_data_filter->($user_input);
    return { success => 0, message => 'Missing required fields: user_id and moniker' }
        unless $user_data;

    # Filter for Auth - gets ONLY user_id and password
    my $auth_data = $auth_data_filter->($user_input);
    return { success => 0, message => 'Missing required field: password' }
        unless $auth_data;

    my $user_id = $auth_data->{user_id};

    # Step 1: Register user in Users component (password automatically excluded)
    my $register_result = $self->users->register_user($user_data);
    unless ($register_result->{success}) {
        return { success => 0, message => $register_result->{message} };
    }

    # Step 2: Set password in Auth component
    my $enroll = $self->auth->enroll($user_id, $auth_data->{password});
    my ($pwd_ok, $pwd_msg) = ($enroll->{success}, $enroll->{message});
    unless ($pwd_ok) {
        # Rollback: delete the user record since password failed
        $self->users->delete_user($user_id);
        return { success => 0, message => $pwd_msg || 'Failed to set password' };
    }

    return {
        success => 1,
        message => "User '$user_id' added successfully",
        user_id => $user_id,
    };
}

# Remove user: delete from all components (Auth, Users, Sessions, concierge mapping)
sub remove_user ($self, $user_id) {
    # Removes user from all Concierge components
    # Attempts all deletions with graceful handling
    # Application should handle higher-level cleanup (files, assets) before calling this

    return { success => 0, message => 'user_id is required' }
        unless defined $user_id && length($user_id);

    my @deleted_from;
    my @warnings;

    # Step 1: Delete from Users component
    my $users_result = $self->users->delete_user($user_id);
    if ($users_result->{success}) {
        push @deleted_from, 'Users';
    } else {
        push @warnings, "Users: $users_result->{message}";
    }

    # Step 2: Delete from Auth component
    my $revoked = $self->auth->revoke($user_id);
    my ($auth_ok, $auth_msg) = ($revoked->{success}, $revoked->{message});
    if ($auth_ok) {
        push @deleted_from, 'Auth';
    } else {
        push @warnings, "Auth: " . ($auth_msg || 'deletion failed');
    }

    # Step 3: Find and delete session (if user has active session)
    my $session_id;
    my $user_key_to_delete;

    # Search user_keys mapping for this user_id
    my $found = $self->_user_key_find_by_user_id($user_id);
    if ($found) {
        $user_key_to_delete = $found->{user_key};
        $session_id = $found->{session_id};
    }

    # Delete session if found
    if ($session_id) {
        my $session_result = $self->sessions->delete_session($session_id);
        if ($session_result->{success}) {
            push @deleted_from, 'Sessions';
        } else {
            push @warnings, "Sessions: $session_result->{message}";
        }
    }

    # Step 4: Remove from concierge user_keys mapping
    if ($user_key_to_delete) {
        my $remove_result = $self->_user_key_remove($user_key_to_delete);
        if ($remove_result->{success}) {
            push @deleted_from, 'concierge mapping';
        } else {
            push @warnings, "Concierge mapping: failed to save";
        }
    }

    # Step 5: Revoke administrator status, if any (a removed user cannot
    # remain an administrator; refuse only if this would leave zero
    # administrators where at least one previously existed elsewhere --
    # remove_user() doesn't enforce the last-administrator guard itself,
    # since removing the account entirely is a stronger operation than
    # revoke_administrator() and the operator performing it is trusted
    # by virtue of being able to call remove_user() at all)
    if ($self->_is_administrator($user_id)) {
        $self->{db}->do('DELETE FROM administrators WHERE user_id = ?', undef, $user_id);
        push @deleted_from, 'administrator status';
    }

    # Build response
    my $message = scalar(@deleted_from)
        ? "User '$user_id' removed from: " . join(', ', @deleted_from)
        : "User '$user_id' not found in any component";

    return {
        success => 1,
        message => $message,
        user_id => $user_id,
        deleted_from => \@deleted_from,
        (@warnings ? (warnings => \@warnings) : ()),
    };
}

# Verify user: check if user exists in both Auth and Users components
sub verify_user ($self, $user_id) {
    # Verifies user exists and checks for data consistency
    # User is considered verified only if present in BOTH components

    return { success => 0, message => 'user_id is required' }
        unless defined $user_id && length($user_id);

    # Check Auth component (password file)
    my $auth_exists = $self->auth->is_id_known($user_id)->{known};

    # Check Users component (user data store)
    my $user_result = $self->users->get_user($user_id);
    my $users_exists = $user_result->{success};

    # User is verified if in BOTH components
    my $verified = $auth_exists && $users_exists;

    my $response = {
        success => 1,
        verified => $verified,
        exists_in_auth => $auth_exists,
        exists_in_users => $users_exists,
    };

    # Add user_status if available
    if ($users_exists && exists $user_result->{user}{user_status}) {
        $response->{user_status} = $user_result->{user}{user_status};
    }

    # Warn if inconsistent (exists in one but not both)
    if ($auth_exists != $users_exists) {
        $response->{warning} = 'User exists in only one component - data inconsistency detected';
    }

    return $response;
}

# Update user data: modify user record in Users component
sub update_user_data ($self, $user_id, $update_data) {
    return { success => 0, message => 'user_id is required' }
        unless defined $user_id && length($user_id);

    return { success => 0, message => 'update_data must be a hash reference' }
        unless ref $update_data eq 'HASH';

    # Filter update data (excludes user_id, password, confirm_password)
    my $filtered_updates = $user_update_filter->($update_data);
    return { success => 0, message => 'No valid fields to update' }
        unless $filtered_updates && keys %$filtered_updates;

    # Update user in Users component
    my $update_result = $self->users->update_user($user_id, $filtered_updates);
    unless ($update_result->{success}) {
        return { success => 0, message => $update_result->{message} };
    }

    return {
        success => 1,
        message => "User '$user_id' updated successfully",
        user_id => $user_id,
    };
}

# Get user data: retrieve user profile from Users component
sub get_user_data ($self, $user_id, @fields) {
    # Retrieves user profile data fields
    # If @fields specified, returns only those fields
    # Otherwise returns all user data

    return { success => 0, message => 'user_id is required' }
        unless defined $user_id && length($user_id);

    # Get user from Users component
    my $user_result = $self->users->get_user($user_id);
    return { success => 0, message => $user_result->{message} || 'User not found' }
        unless $user_result->{success};

    my $user_data = $user_result->{user};

    # If specific fields requested, return only those that exist
    if (@fields) {
        my %selected;
        for my $field (@fields) {
            $selected{$field} = $user_data->{$field} if exists $user_data->{$field};
        }
        return { success => 1, user => \%selected };
    }

    # Otherwise return all data
    return { success => 1, user => $user_data };
}

# List users: retrieve list of user_ids, optionally with full data
sub list_users ($self, $filter='', $options={}) {
    # Returns user_ids by default
    # With include_data => 1: fetches full user records
    # With fields => [...]: returns only specified fields per user

    # Get user_ids from Users component
    my $list_result = $self->users->list_users($filter);
    return { success => 0, message => $list_result->{message} || 'Failed to list users' }
        unless $list_result->{success};

    my $user_ids = $list_result->{user_ids} // [];

    # If only IDs requested, return them with count
    unless ($options->{include_data}) {
        return {
            success => 1,
            user_ids => $user_ids,
            count => scalar(@$user_ids),
        };
    }

    # Fetch full data for each user
    my %users;  # Hash indexed by user_id for easy lookup
    my @fields = $options->{fields} ? $options->{fields}->@* : ();

    for my $user_id (@$user_ids) {
        my $data = $self->get_user_data($user_id, @fields);
        $users{$user_id} = $data->{user} if $data->{success};
    }

    return {
        success => 1,
        user_ids => $user_ids,  # Preserve order
        users => \%users,       # Hash for easy lookup
        count => scalar(keys %users),
    };
}

# Build closures that give a User object backend access to its data store
# Called by any Concierge method that creates a logged-in User object
sub _make_user_closures ($self, $user_id) {
    my $get_user_data = sub (@fields) {
        my $result = $self->users->get_user($user_id);
        return $result unless $result->{success};

        if (@fields) {
            my %selected = map { $_ => $result->{user}{$_} }
                           grep { exists $result->{user}{$_} }
                           @fields;
            return { success => 1, user => \%selected };
        }
        return $result;
    };

    my $update_user_data = sub ($updates) {
        return $self->users->update_user($user_id, $updates);
    };

    my $verify_password = sub ($password) {
        return $self->verify_password($user_id, $password);
    };

    my $reset_password = sub ($new_password) {
        return $self->reset_password($user_id, $new_password);
    };

    return ($get_user_data, $update_user_data, $verify_password, $reset_password);
}

# Admit visitor: assign user_key only (no session, no user data)
sub admit_visitor ($self) {
	my $visitor_id = $self->auth->gen_random_string(13)
		or return { success => 0, message => "Couldn't generate visitor ID" };

	# Create user object for visitor (no session, no user_data, no backend access)
	my $user = Concierge::Desk::User->enable_user($visitor_id, {
		user_key => $visitor_id,  # Use visitor_id as user_key
	});

	return {
		success    => 1,
		user       => $user,
		is_visitor => 1,
	};
}

# Checkin guest: assign a session with no user data backend or authentication
sub checkin_guest ($self, $session_opts={}) {
	my $guest_id = $self->auth->gen_random_string(13)
		or return { success => 0, message => "Couldn't generate guest ID" };

	# Shorter timeout for anonymous
	my $timeout = $session_opts->{timeout}
		// $self->{config}{anonymous_timeout}
        // 1800;  # 30 minutes default

	# Create session using Sessions manager
	my $result = $self->sessions->new_session(
		user_id => $guest_id,
		session_timeout => $timeout,
	);
	return { success => 0, message => $result->{message} }
		unless $result->{success};

	my $session = $result->{session};
	my $session_id = $session->session_id();

	# Guest has a session, so it can log itself out, even though it has
	# no Auth-backed identity for the password-related closures.
	my $logout = sub { $self->logout_user($session_id) };
	my $session_valid = sub { $self->sessions->get_session($session_id) };

	# Create user object for guest (no user_data, no data-backend closures)
	my $user = Concierge::Desk::User->enable_user($guest_id, {
		session        => $session,
		user_key       => $guest_id,  # Use guest_id as user_key for simplicity
		_logout        => $logout,
		_session_valid => $session_valid,
	});

	# Store user_key mapping
	$self->_user_key_store($user->user_key(), $guest_id, $session_id);

	return {
		success  => 1,
		user     => $user,
		is_guest => 1,
	};
}

sub login_guest($self, $user_input, $guest_user_key) {
    # Convert guest to logged-in user, transferring session data (shopping cart, etc.)
    # $user_input: hashref with user_id, moniker, password (and optional email, etc.)
    # Registers a new user account unless user_id already belongs to a known
    # user, in which case this just logs them in -- transferring the guest's
    # session data either way.

    # Step 1: Lookup guest's session_id from user_key mapping
    my $guest_mapping = $self->_user_key_lookup($guest_user_key);
    return { success => 0, message => 'Guest user_key not found' }
        unless $guest_mapping;

    my $guest_session_id = $guest_mapping->{session_id};

    # Step 2: Get guest session and extract its data
    my $session_result = $self->sessions->get_session($guest_session_id);
    return { success => 0, message => 'Guest session not found' }
        unless $session_result->{success};

    my $guest_session = $session_result->{session};
    my $guest_data_result = $guest_session->get_data();
    my $guest_data = $guest_data_result->{value} || {};

    # Step 3: Register a new user account (Auth + Users), unless user_id
    # already belongs to a known user -- then skip straight to login.
    my $user_id = $user_input->{user_id};
    my $is_known_user = 0;

    if (defined $user_id && length $user_id) {
        my $verify = $self->verify_user($user_id);
        if ($verify->{exists_in_auth} || $verify->{exists_in_users}) {
            return { success => 0, message => "Account '$user_id' is in an inconsistent state; contact support" }
                unless $verify->{verified};
            $is_known_user = 1;
        }
    }

    unless ($is_known_user) {
        my $add_result = $self->add_user($user_input);
        return $add_result unless $add_result->{success};
    }

    # Step 4: Log in the (new or known) user (authenticate, create session, get User object)
    my $auth_data = $auth_data_filter->($user_input);
    my $login_result = $self->login_user({
        user_id  => $auth_data->{user_id},
        password => $auth_data->{password},
    });
    return $login_result unless $login_result->{success};

    my $user = $login_result->{user};

    # Step 5: Transfer guest session data to new user's session
    if (%$guest_data) {
        my $new_session = $user->session();
        if ($new_session) {
            $new_session->set_data($guest_data);
            $new_session->save();
        }
    }

    # Step 6: Delete guest session
    $self->sessions->delete_session($guest_session_id);

    # Step 7: Remove guest user_key mapping
    $self->_user_key_remove($guest_user_key);

    return {
        success => 1,
        message => 'Guest converted to logged-in user',
        user    => $user,
    };
}

# Restore user: reconstruct User object from a user_key (e.g., from a cookie)
sub restore_user ($self, $user_key) {
    return { success => 0, message => 'user_key is required' }
        unless defined $user_key && length($user_key);

    # Step 1: Lookup user_key in mapping
    my $mapping = $self->_user_key_lookup($user_key);
    return { success => 0, message => 'user_key not found' }
        unless $mapping;

    my $user_id    = $mapping->{user_id};
    my $session_id = $mapping->{session_id};

    # Step 2: Retrieve session (validates it still exists and hasn't expired)
    my $session_result = $self->sessions->get_session($session_id);
    unless ($session_result->{success}) {
        # Session gone or expired -- clean up stale mapping
        $self->_user_key_remove($user_key);
        return { success => 0, message => 'Session expired' };
    }

    my $session = $session_result->{session};

    # Step 3: Determine user type -- logged-in or guest
    my $user_result = $self->users->get_user($user_id);

    if ($user_result->{success}) {
        # Logged-in user: rebuild with user data and backend closures
        my ($get, $update, $verify_password, $reset_password) = $self->_make_user_closures($user_id);
        my $logout = sub { $self->logout_user($session_id) };
        my $session_valid = sub { $self->sessions->get_session($session_id) };
        my $user = Concierge::Desk::User->enable_user($user_id, {
            session           => $session,
            user_data         => $user_result->{user},
            user_key          => $user_key,
            is_administrator  => $self->_is_administrator($user_id),
            _get_user_data    => $get,
            _update_user_data => $update,
            _verify_password  => $verify_password,
            _reset_password   => $reset_password,
            _logout           => $logout,
            _session_valid    => $session_valid,
        });

        return {
            success => 1,
            message => 'User restored',
            user    => $user,
        };
    }
    else {
        # Guest: session only, no user data -- but a session still means
        # it can log itself out.
        my $logout = sub { $self->logout_user($session_id) };
        my $session_valid = sub { $self->sessions->get_session($session_id) };
        my $user = Concierge::Desk::User->enable_user($user_id, {
            session        => $session,
            user_key       => $user_key,
            _logout        => $logout,
            _session_valid => $session_valid,
        });

        return {
            success  => 1,
            message  => 'Guest restored',
            user     => $user,
            is_guest => 1,
        };
    }
}

# Login user: authenticate, create session, assign user_key and store external_key mapping
sub login_user ($self, $credentials, $session_opts={}) {
    # Step 0: Get credentials
    my $auth_data = $auth_data_filter->($credentials);
    return { success => 0, message => 'Missing user_id or password' }
        unless $auth_data;

    my $user_id = $auth_data->{user_id};
    my $password = $auth_data->{password};

    # Step 1: Get user from database
    my $user_result = $self->users->get_user($user_id);
    return { success => 0, message => 'User not found' }
        unless $user_result->{success};

    # Step 2: Authenticate with ID & password
    my $authed = $self->auth->authenticate($user_id, $password);
    my ($auth_ok, $auth_msg) = ($authed->{success}, $authed->{message});
    return { success => 0, message => $auth_msg || 'Authentication failed' }
        unless $auth_ok;

    # Step 3: Create session
    my $session_result = $self->sessions->new_session(
        user_id         => $user_id,
        %{ $session_opts || {} },
    );
    return { success => 0, message => $session_result->{message} || 'Failed to create session' }
        unless $session_result->{success};

    my $session = $session_result->{session};
    my $session_id = $session->session_id();

    # Create user object for logged-in user
    my ($get, $update, $verify_password, $reset_password) = $self->_make_user_closures($user_id);
    my $logout = sub { $self->logout_user($session_id) };
    my $session_valid = sub { $self->sessions->get_session($session_id) };
    my $user = Concierge::Desk::User->enable_user($user_id, {
        session           => $session,
        user_data         => $user_result->{user},
        is_administrator  => $self->_is_administrator($user_id),
        _get_user_data    => $get,
        _update_user_data => $update,
        _verify_password  => $verify_password,
        _reset_password   => $reset_password,
        _logout           => $logout,
        _session_valid    => $session_valid,
    });

    # Store user_key mapping
    $self->_user_key_store($user->user_key(), $user_id, $session_id);

    return {
        success => 1,
        message => 'Login successful',
        user    => $user,
    };
}

# Verify password: check if password is correct for user
sub verify_password ($self, $user_id, $password) {
    # Verifies if provided password is correct for the user
    # Usually not needed - if user has valid session/user_key, they're already authenticated
    # Use cases: sensitive operations requiring re-authentication, admin verification, etc.
    # Most password resets don't need this - session authentication is sufficient

    # Minimal validation - application controls when this is called
    return { success => 0, message => 'user_id is required' }
        unless defined $user_id && length($user_id);

    return { success => 0, message => 'password is required' }
        unless defined $password && length($password);

    # Check password via Auth component
    my $authed = $self->auth->authenticate($user_id, $password);
    my ($pwd_ok, $pwd_msg) = ($authed->{success}, $authed->{message});

    return {
        success => $pwd_ok ? 1 : 0,
        message => $pwd_msg || ($pwd_ok ? 'Password verified' : 'Invalid password'),
        user_id => $user_id,
    };
}

# Reset password: set user's new password
sub reset_password ($self, $user_id, $new_password) {
    # Changes user password using Auth component
    # Application is responsible for verifying user identity and old password if needed

    return { success => 0, message => 'user_id is required' }
        unless defined $user_id && length($user_id);

    return { success => 0, message => 'new_password is required' }
        unless defined $new_password && length($new_password);

    # Reset existing password using Auth's change_credentials
    # Pass through Auth's messages (Auth provides detailed error messages)
    my $changed = $self->auth->change_credentials($user_id, $new_password);
    my ($reset_ok, $reset_msg) = ($changed->{success}, $changed->{message});

    return {
        success => $reset_ok ? 1 : 0,
        message => $reset_msg || ($reset_ok ? 'Password reset successful' : 'Password reset failed'),
        user_id => $user_id,
    };
}

# Logout user: delete session and remove from concierge mapping
sub logout_user ($self, $session_id) {
    # Logs out user by deleting their session
    # Removes from concierge user_keys mapping

    return { success => 0, message => 'No session provided for logout' }
        unless defined $session_id && length($session_id);

    # Step 1: Verify session exists
    my $session_check = $self->sessions->get_session($session_id);
    unless ($session_check->{success}) {
        return { success => 0, message => 'Session not found for logout' };
    }

    # Step 2: Find user_key for this session (to remove from mapping)
    my $user_key_to_delete;
    my $user_id;

    my $found = $self->_user_key_find_by_session_id($session_id);
    if ($found) {
        $user_key_to_delete = $found->{user_key};
        $user_id = $found->{user_id};
    }

    # Step 3: Delete session from Sessions component
    my $delete_result = $self->sessions->delete_session($session_id);
    unless ($delete_result->{success}) {
        return { success => 0, message => $delete_result->{message} || 'Failed to delete session' };
    }

    # Step 4: Remove from concierge user_keys mapping
    if ($user_key_to_delete) {
        my $remove_result = $self->_user_key_remove($user_key_to_delete);
        unless ($remove_result->{success}) {
            return { success => 0, message => 'Session deleted but failed to update mapping' };
        }
    }

    return {
        success => 1,
        message => 'Logout successful',
        session_id => $session_id,
        ($user_id ? (user_id => $user_id) : ()),
    };
}

# =============================================================================
# ADMINISTRATOR TIER
# =============================================================================
# See bootstrap_administrator() in Concierge::Desk::Setup for how the
# very first administrator is designated -- there is no runtime path to
# create one from nothing; grant_administrator() always requires an
# existing administrator to act.

# Grant administrator status to another existing user. Requires the
# granting user to be a live, currently-privileged administrator.
sub grant_administrator ($self, $granting_user, $target_user_id) {
    return { success => 0, message => 'A logged-in administrator is required to grant administrator status' }
        unless $self->_require_live_administrator($granting_user);

    return { success => 0, message => 'target user_id is required' }
        unless defined $target_user_id && length $target_user_id;

    my $target_result = $self->users->get_user($target_user_id);
    return { success => 0, message => "User '$target_user_id' not found" }
        unless $target_result->{success};

    if ($self->_is_administrator($target_user_id)) {
        return {
            success => 1,
            message => "'$target_user_id' is already an administrator",
            user_id => $target_user_id,
        };
    }

    my $sth = $self->{db}->prepare(
        'INSERT INTO administrators (user_id, granted_by, granted_at) VALUES (?, ?, ?)'
    );
    return { success => 0, message => "Failed to prepare administrator grant: " . $self->{db}->errstr }
        unless $sth;
    $sth->execute($target_user_id, $granting_user->user_id, time())
        or return { success => 0, message => "Failed to grant administrator status: " . $sth->errstr };

    return {
        success => 1,
        message => "'$target_user_id' granted administrator status",
        user_id => $target_user_id,
    };
}

# Revoke administrator status from another user. Refuses to remove the
# last remaining administrator, so an app can never lock itself out of
# its own administrator tier entirely.
sub revoke_administrator ($self, $granting_user, $target_user_id) {
    return { success => 0, message => 'A logged-in administrator is required to revoke administrator status' }
        unless $self->_require_live_administrator($granting_user);

    return { success => 0, message => 'target user_id is required' }
        unless defined $target_user_id && length $target_user_id;

    return { success => 0, message => "'$target_user_id' is not an administrator" }
        unless $self->_is_administrator($target_user_id);

    return { success => 0, message => 'Cannot revoke the last remaining administrator' }
        if $self->_administrator_count() <= 1;

    $self->{db}->do('DELETE FROM administrators WHERE user_id = ?', undef, $target_user_id)
        or return { success => 0, message => "Failed to revoke administrator status: " . $self->{db}->errstr };

    return {
        success => 1,
        message => "'$target_user_id' administrator status revoked",
        user_id => $target_user_id,
    };
}

# List every user_key mapping (user_key / user_id / session_id). Read-only,
# administrator-only: this is Concierge's own internal cookie-to-identity
# bookkeeping, not app user data -- see the "User Keys" and "Administrator
# Tier" sections below for why this is gated by the administrator tier
# rather than Users' app-configurable access_level field.
sub list_user_keys ($self, $user) {
    return { success => 0, message => 'A logged-in administrator is required' }
        unless $self->_require_live_administrator($user);

    my $rows = $self->_user_key_list_all();
    return {
        success   => 1,
        user_keys => $rows,
        count     => scalar(@$rows),
    };
}

# List every core and added component: class/backend, installed version,
# and (for added components) the declarative components.$name config and
# this process's current state (available/unavailable/deferred).
# Read-only, administrator-only, same rationale as list_user_keys()
# above: operational visibility into Concierge's own setup, not app
# business data. Deliberately excludes 'auth_args' and any added
# component's 'payload' -- see where open_desk() builds _core_backends/
# _components_config for why those are never even retained.
sub list_components ($self, $user) {
    return { success => 0, message => 'A logged-in administrator is required' }
        unless $self->_require_live_administrator($user);

    my %core;
    for my $name (qw(auth sessions users)) {
        my $backend_class = $self->{_core_backends}{$name};
        $core{$name} = {
            backend_class => $backend_class,
            version       => $backend_class->VERSION,
        };
    }

    my %added;
    for my $display_name (keys %{ $self->{_components_config} // {} }) {
        my %entry = %{ $self->{_components_config}{$display_name} };
        my $attached = $self->{$display_name};
        $entry{state}
            = $attached->isa('Concierge::Desk::UnavailableComponent') ? 'unavailable'
            : $attached->isa('Concierge::Desk::DeferredComponent')    ? 'deferred'
            :                                                           'available';
        $entry{version} = $entry{class}->VERSION;
        $added{$display_name} = \%entry;
    }

    return {
        success => 1,
        core    => \%core,
        added   => \%added,
    };
}

1;

__END__

=head1 NAME

Concierge - Extensible service layer that manages the relationship
between an application and its users.

=head1 VERSION

v0.15.2

=head1 SYNOPSIS

    use Concierge;

    # Open an existing desk (created by Concierge::Desk::Setup)
    my $desk = Concierge->open_desk('./desk');
    my $concierge = $desk->{concierge};

    # Register a user
    $concierge->add_user({
        user_id  => 'alice',
        moniker  => 'Alice',
        email    => 'alice@example.com',
        password => 'secret123',
    });

    # Log in -- returns a Concierge::Desk::User object
    my $login = $concierge->login_user({
        user_id  => 'alice',
        password => 'secret123',
    });
    my $user = $login->{user};

    # User object provides direct access
    say $user->moniker;         # "Alice"
    say $user->session_id;      # random hex string
    say $user->is_logged_in;    # 1

    # Restore user from a cookie on next request
    my $restore = $concierge->restore_user($user->user_key);
    my $same_user = $restore->{user};

    # Log out -- via Concierge, or directly on the user object
    $concierge->logout_user($user->session_id);
    $user->logout;

=head1 CONCEPTS

Concierge is built around four ideas: it is I<extensible>, it behaves as a
I<service layer>, it I<orchestrates> rather than reimplements, and it exists
to simplify an application's access to I<operational resources>. The sections below
define each term as used throughout this documentation; L</Architecture> and
L</EXTENSIBILITY> further down build on them.

=head2 Extensible

Concierge is extensible in two independent ways:

=over 4

=item *

Each identity-core component (Auth, Sessions, Users) is itself extensible as
to backend and storage configuration -- see each component's own POD, and
L</Component Substitution> for replacing a component outright.

=item *

Components beyond the identity core may be added to a desk. Concierge can
treat an added component purely as a pass-through:

    my $res = $concierge->{'OthComp'}->OthCompMthd();
    my $res = $concierge->OthComp->OthCompMthd();
    my $OthCompObj = $concierge->OthComp;
    # or my $OthCompObj = $concierge->{'OthComp'};
    my $res = $OthCompObj->OthCompMthd(); # $concierge no longer involved

See L</Additional Components>.

=back

=head2 Service Layer

Concierge is a I<service layer>: application code depends on it to manage the
configured components without crashing or interfering with the application's control
flow. It is designed so that a partially-working concierge is never returned,
and failures are never silent.

=over 4

=item *

The setup methods (C<build_desk()> or C<build_quick_desk()>) must validate their entire
configuration or fail with messages. If setup succeeds, the Concierge
config for the app is saved.

=item *

The runtime method, C<open_desk()> must fully instantiate the desk's saved
configuration or fail with messages. If open_desk() succeeds, it will return 
a fully capable concierge to the app.

=item *

Nearly every setup validation failure -- a missing or unknown
backend, a missing required setting, a component's C<setup()> failing --
returns a structured C<< { success => 0, message => '...' } >> response
rather than raising an exception. The one exception is a failure to create a
storage directory on disk, which is treated as an unrecoverable environment
problem and raises an exception instead.

Most open_desk() instantiation problems (an outdated config
format, a corrupt config file, an auth backend that fails to initialize) are
likewise returned as structured failures. Two cases are stricter and raise an
exception instead: the desk directory itself does not exist, or a
non-optional added component fails to instantiate. An added component marked
C<optional> does not raise in this case -- see
L<Concierge::Desk::UnavailableComponent>.

Failure of C<open_desk()> itself is the sole post-setup exception.

=item *

With the protections in setup methods and C<open_desk()>, any failure is 
always clearly reported, and a concierge desk location or object 
is only ever handed back to the application if it is fully functional.

=item *

Once a desk is open, the concierge suite's API methods are never fatal to the
application: every API method returns a structured response indicating success
or failure (see L</Return Values>), so the application always retains
control flow.

=back

=head2 Orchestration

Concierge's job is to coordinate access to services and resources an
application needs, not to reimplement them. Depending on the component, this
takes one of two forms:

=over 4

=item *

For the identity core, Concierge directly provides the capability:
C<login_user()> authenticates via Auth, retrieves a record from Users, and
creates a session via Sessions in one coordinated call.

=item *

For added components, Concierge assures the availability of specified components; a
component must satisfy the minimal contract in L<Concierge::Desk::Component> so
it can be loaded and reached through the concierge. Concierge does not
inherit from an added component or in any way intervene in its operations - that is for the
application as it uses the component.

=back

=head2 Operational Resources

An application's "operational resources" are the services and data stores
that support its main purpose without being that purpose -- authentication,
sessions, and user records are the built-in examples, but the term applies
equally to anything an application uses to support its main functionality. 

Concierge is deliberately agnostic about what an operational resource actually
is: other than the identity core components, an added component needs only
to satisfy the contract in L<Concierge::Desk::Component> to be set up, 
deployed, and provided to the application the same way.

=head1 DESCRIPTION

Concierge manages the relationship between an application and its users:
identity, sessions, access, and the information an application keeps
about who is using it. It does this through an extensible service layer
-- see L</CONCEPTS> for the terms used throughout this documentation.

Applications primarily interact with Concierge and the L<Concierge::Desk::User>
objects it returns; most operations never require touching a component
module directly. When a needed operation isn't exposed as a Concierge-level
method, any component -- identity-core or added -- remains reachable
through its own accessor (see L</Component Accessors> and L</EXTENSIBILITY>).

=head2 What the Suite Provides

Concierge handles orchestration -- coordinating components and returning
consistent structured results. As L</Orchestration> above describes,
this takes one of two co-equal forms: direct, built-in coordination for
the identity core, or assured availability for whatever additional
components a desk is configured with.

The identity core -- Auth, Sessions, and Users -- ships with every
installation and is described in detail below. An added component is
just as much a capability of the suite once it's attached to a desk; see
L</Additional Components> for how those are configured, loaded, and
reached.

B<Authentication> (L<Concierge::Auth>): Argon2id password hashing and
verification; no plaintext credentials are ever written to disk. Also
provides random token, UUID, word-passphrase, and hex-ID generators. The
component is substitutable: any replacement implementing the same method
contract (C<authenticate>, C<enroll>, C<change_credentials>, etc. -- see
L<Concierge::Auth::Base>) can replace it for LDAP, OAuth, or any other
scheme.

B<Sessions> (L<Concierge::Sessions>): Full session lifecycle -- creation,
retrieval, expiry, and cleanup -- with SQLite, file, or in-memory storage.
Sessions carry arbitrary key/value data. A single-session-per-user policy
is enforced: creating a new session automatically removes any prior session
for that user. Expired sessions are cleaned up each time a desk is opened.

B<User Records> (L<Concierge::Users>): User data store with a configurable
field schema. Standard fields (C<moniker>, C<email>, C<phone>,
C<access_level>, C<user_status>, C<term_ends>, and others) are built in and
can be selectively overridden. Applications add their own fields via
C<app_fields> at setup time. Provides built-in SQLite, YAML, and CSV/TSV
backends, with filtering and listing operations.

For the full API of any component, see its own documentation.

=head2 Desks

A I<desk> is a storage directory containing the configuration for the
application's concierge. Normally the data and any config files for the 
identity core components are kept there, and any additional components 
may be configured for that as well. At the same time, paths may be provided
to other locations to accommodate considerations such as security and
interfacing with existing systems.

Use L<Concierge::Desk::Setup> to create a desk, then C<open_desk()> to load
it at runtime.

=head2 User Participation Levels

Concierge provides three graduated levels of user participation, each
returning a L<Concierge::Desk::User> object:

=over 4

=item B<Visitor> -- C<admit_visitor()>

Assigned a unique identifier only. No session, no stored data. Suitable for
anonymous tracking (e.g., cookies).

=item B<Guest> -- C<checkin_guest()>

Assigned an identifier and a session. Can store temporary data (e.g., a
shopping cart). No authentication or persistent user record.

=item B<Logged-in user> -- C<login_user()>

Authenticated with credentials. Has a session, persistent user data, and
full access to the User object's data methods.

=back

A guest can be converted to a logged-in user with C<login_guest()>,
transferring any session data accumulated during the guest session.

A logged-in user may additionally hold Concierge's own B<administrator>
designation -- not a fourth participation level in the same structural
sense as the three above (it requires being logged in, rather than
replacing it), but a privilege flag Concierge tracks for its own
purposes. See L</Administrator Tier> below.

=head2 User Keys

Each active user (guest or logged-in) is tracked by a I<user_key> -- a
random token stored in the concierge's C<user_keys> mapping alongside the
user's C<user_id> and C<session_id>. This mapping is persisted in
C<concierge.db>, a small SQLite store in the desk directory, and
synchronized against active sessions when the desk is opened.

Every lookup against this mapping (C<restore_user()>, C<logout_user()>,
and the internal helpers behind them) is scoped to the single
C<user_key> or C<session_id> the caller already holds -- none of them
enumerate the mapping or can return another user's row. The mapping is
only ever readable in bulk through C<list_user_keys()>, which requires a
logged-in, live-verified administrator (see L</Administrator Tier>).
Multi-worker safety, described next, is about keeping each user's own
record correct and current for themselves -- it does not grant any
worker, or any user, visibility into another user's data.

Storing this mapping in SQLite rather than a single in-memory hash (the
original design, backed by C<user_keys.json>) is deliberate: every read
and write goes straight to the shared store, so if one worker handles a
user's login or logout, a later request from that I<same> user landing
on a different worker still sees the up-to-date result instead of a
stale, process-cached one. SQLite's own locking also closes the
read-modify-write race that an in-memory-plus-reload approach could only
narrow. See L</list_user_keys> for inspecting this mapping
(administrator-only).

=head2 Administrator Tier

Independent of C<user_keys>, C<concierge.db> also tracks an
B<administrator> tier -- a Concierge-owned privilege flag, deliberately
separate from Users' app-configurable C<access_level> field. The
distinction matters because C<access_level>'s option set is defined
per-app via C<field_overrides> and may not even include a value meaning
"admin"; Concierge cannot and does not infer administrator status from
it. Administrator status instead governs visibility into Concierge's own
internal state (currently: C<list_user_keys()> and C<list_components()>),
not an app's business logic -- an app is free to use C<access_level>
however it likes for its own purposes, in addition to or independent of
who holds administrator status here.

There is no runtime path to create the first administrator from
nothing. L<Concierge::Desk::Setup/bootstrap_administrator> designates
exactly one, one time only (it refuses to run again once any
administrator exists), for a C<user_id> that must already be a real,
registered user. After that, only an existing administrator can grant or
revoke the status of another user, via C<grant_administrator()> and
C<revoke_administrator()> below -- both require the acting user to be a
logged-in administrator verified I<live> against the C<administrators>
table, not a cached C<$user-E<gt>is_administrator> snapshot, since
privilege can be revoked mid-session. C<revoke_administrator()> refuses
to remove the last remaining administrator.

=head2 Return Values

All methods return a hashref with at least C<success> (0 or 1) and
C<message>:

    # Success
    { success => 1, message => '...', ... }

    # Failure
    { success => 0, message => 'error description' }

Success responses include additional fields relevant to the operation:

=over 4

=item *

User lifecycle methods (C<login_user()>, C<restore_user()>, C<checkin_guest()>,
C<admit_visitor()>, C<login_guest()>) return C<user>, a L<Concierge::Desk::User>
object. Guest and visitor results also set C<is_guest> or C<is_visitor> to 1.

=item *

C<open_desk()> returns C<concierge>, the ready-to-use Concierge object, and,
if the C<user_keys> cleanup-sync step hit a database error or an optional
added component resolved to L<Concierge::Desk::UnavailableComponent>,
C<warnings> (arrayref) -- the desk is still returned open and usable.

=item *

User management methods return C<user_id>. C<remove_user()> also returns
C<deleted_from> (arrayref of component names) and, if any deletion failed,
C<warnings> (arrayref).

=item *

C<verify_user()> returns C<verified> (0 or 1), C<exists_in_auth>, and
C<exists_in_users>.

=item *

C<list_users()> returns C<user_ids> (arrayref) and C<count>. With
C<< include_data => 1 >>, also returns C<users> (hashref keyed by user_id).

=back

See the individual method descriptions below for the complete field list.

Methods never C<die> during normal operation. The one exception is
C<open_desk()>, which uses C<Carp::croak> to locate the problem -- either
the desk directory does not exist, or a non-optional added component (see
L</Additional Components>) fails to load.

=head2 Multi-Worker / Multi-Process Deployments

Concierge is safe to run behind multiple workers or processes sharing the
same desk -- e.g. Starman C<--workers N>, a prefork server, or several
FCGI processes. All of Concierge's own shared state (the C<user_keys>
mapping, the administrator tier) lives in C<concierge.db>, a SQLite store
every worker reads and writes directly. This guarantees that each
individual user's own login/logout state is correct and current no
matter which worker handles their next request. It is not a channel for
cross-user visibility: see L</User Keys> for how every lookup stays
scoped to the single user making it, regardless of worker count.

This has been the intent since C<user_keys> was introduced; it was only
fully realized as of v0.14.0, after a staleness bug surfaced under a test
application with concurrent users. An earlier design cached the mapping
in memory once per worker process, so a login or logout handled by one
worker could still look stale -- to that I<same> user's own next
request, if a different worker happened to handle it -- never to any
other user. Moving the mapping into C<concierge.db> fixed this. See
L</User Keys> for the storage mechanism in detail.

=head2 Architecture

Concierge ships with three I<identity core> components:

=over 4

=item L<Concierge::Auth> -- credential storage and verification

=item L<Concierge::Sessions> -- session lifecycle and persistence

=item L<Concierge::Users> -- user records with configurable field schemas

=back

These three are tightly orchestrated: a single C<login_user()> call
authenticates via Auth, retrieves a record from Users, and creates a
session through Sessions.  This coordination is what the identity core
exists to provide -- applications interact with the Concierge API and
the L<Concierge::Desk::User> objects it returns, not with the components
directly. It is one of the two orchestration forms described in
L</CONCEPTS>, not the whole of what Concierge does: the same
Concierge-level API also assures the availability of any added
component, reached through its own accessor, with the application
composing its own capabilities from what it gets back.

The identity core is designed to be sufficient on its own, but the
component pattern it follows -- backend abstraction, setup-time
configuration, and Concierge-level orchestration -- is intentionally
replicable.  Each identity core component can also be substituted with
a conforming replacement, and additional components (Organizations,
Assets, etc.) can be added by following the same conventions.  See
L</EXTENSIBILITY> for details, and L</CONCEPTS> for the ideas behind it.

=head1 METHODS

=head2 Desk Management

=head3 open_desk

    my $result = Concierge->open_desk($desk_location);
    my $concierge = $result->{concierge};

Opens an existing desk directory created by L<Concierge::Desk::Setup>. Reads
the configuration file, instantiates all component modules, loads the
user_keys mapping, and runs session cleanup.

Croaks if C<$desk_location> is not an existing directory, or if a
non-optional added component (see L</Additional Components>) fails to load.

Returns C<< { success => 1, concierge => $obj } >> on success.

=head3 new_concierge

    my $concierge = Concierge->new_concierge();

Low-level constructor: returns a bare, uninitialized C<Concierge> object with
no components attached. Used internally by C<open_desk()>. Application code
should use C<open_desk()> (or C<Concierge::Desk::Setup::build_desk()> for
first-time setup) rather than calling this directly.

=head2 Component Accessors

=head3 auth, sessions, users

    my $auth_obj     = $concierge->auth;
    my $sessions_obj = $concierge->sessions;
    my $users_obj    = $concierge->users;

Read-only accessors returning the live, already-instantiated component
object ( L<Concierge::Auth>, L<Concierge::Sessions>, or L<Concierge::Users>,
or a substitute -- see L</EXTENSIBILITY> ) for direct use when an operation
isn't exposed as a Concierge-level convenience method. This is the same
"bare accessor" direct component access described in L</Component Substitution>.

=head2 User Lifecycle

=head3 admit_visitor

    my $result = $concierge->admit_visitor();
    my $user = $result->{user};    # Concierge::Desk::User (visitor)

Creates a visitor with a generated identifier. No session is created
and no data is stored.

=head3 checkin_guest

    my $result = $concierge->checkin_guest(\%session_opts);
    my $user = $result->{user};    # Concierge::Desk::User (guest)

Creates a guest with a generated identifier and a session. The optional
C<%session_opts> hashref may include C<timeout> (in seconds; defaults to
1800).

=head3 login_user

    my $result = $concierge->login_user(\%credentials, \%session_opts);
    my $user = $result->{user};    # Concierge::Desk::User (logged-in)

Authenticates C<user_id> and C<password> from C<%credentials>, retrieves
the user's data record, creates a session, and returns a fully-equipped
User object. If the user already has an active session, the previous
session is replaced.

=head3 restore_user

    my $result = $concierge->restore_user($user_key);
    my $user = $result->{user};    # Concierge::Desk::User (guest or logged-in)

Reconstructs a User object from a C<user_key> (typically stored in a cookie
or URL token). Looks up the key in the concierge mapping, validates the
session, and determines whether the user is a guest or logged-in user.

Logged-in users are restored with their full user data snapshot and backend
closures. Guests are restored with their session only.

If the session has expired, the stale mapping entry is cleaned up and the
method returns failure. The application can then redirect to login or create
a new guest as appropriate.

Returns C<< { success => 1, user => $user } >> on success. Guest restores
also include C<< is_guest => 1 >>.

=head3 login_guest

    my $result = $concierge->login_guest(\%credentials, $guest_user_key);
    my $user = $result->{user};    # Concierge::Desk::User (logged-in)

Converts a guest to a logged-in user. If C<%credentials>' C<user_id> does
not already belong to a known user, registers a new account first (same
requirements as C<add_user()>); if it does belong to a known user (e.g. a
returning customer who browsed as a guest before logging in to pay),
registration is skipped and the existing account is used instead.
Authenticates with C<%credentials>, transfers any data from the guest's
session to the new session, then deletes the guest session and removes
the guest's user_key mapping.

Returns failure if C<user_id> exists in only one of the Auth/Users
components (an inconsistent state) rather than attempting either path.

=head3 logout_user

    my $result = $concierge->logout_user($session_id);

Deletes the session and removes the user_key mapping entry.

Also available directly on the returned user object as C<< $user->logout >>
-- see L<Concierge::Desk::User>. Unlike this method, the user-object form
needs no C<$session_id> argument (it's bound at construction) and works for
both guest and logged-in users, since logout only needs a session, not an
Auth-backed identity.

=head2 Admin Operations

The methods in this section are typically restricted to admin-level app
users, but Concierge itself enforces no such restriction here -- gating
access to them is the application's responsibility, same as any other
app-level routing decision. Contrast with L</Administrator-Gated
Operations> below, where Concierge itself enforces the restriction.

=head3 add_user

    my $result = $concierge->add_user(\%user_input);

Registers a new user. C<%user_input> must include C<user_id>, C<moniker>,
and C<password>. Any additional fields (C<email>, C<phone>, application-
defined fields, etc.) are stored in the Users component. The password is
stored separately in the Auth component and never reaches the user data
store.

If password validation fails, the Users record is rolled back.

=head3 remove_user

    my $result = $concierge->remove_user($user_id);

Removes the user from all components: Users, Auth, Sessions, and the
user_keys mapping. Attempts all deletions; the response includes
C<deleted_from> (arrayref) and C<warnings> (arrayref, if any component
deletion failed).

=head3 verify_user

    my $result = $concierge->verify_user($user_id);

Checks whether C<$user_id> exists in both Auth and Users components.
Returns C<< verified => 1 >> only if present in both. Includes
C<exists_in_auth> and C<exists_in_users> flags, and a C<warning> if
the user exists in one component but not the other.

=head3 list_users

    # IDs only
    my $result = $concierge->list_users($filter, \%options);
    my @ids = @{ $result->{user_ids} };

    # With full data
    my $result = $concierge->list_users('', { include_data => 1 });
    my %users = %{ $result->{users} };

Returns user IDs from the Users component. C<$filter> is a string passed
through to L<Concierge::Users>. With C<< include_data => 1 >>, fetches
each user's full record into a C<users> hash keyed by user_id. With
C<< fields => [...] >>, returns only the specified fields per user.

=head3 get_user_data

    my $result = $concierge->get_user_data($user_id, @fields);
    my $data = $result->{user};

Retrieves user data from the Users component. If C<@fields> is provided,
returns only those fields; otherwise returns all fields.

=head3 update_user_data

    my $result = $concierge->update_user_data($user_id, \%updates);

Updates the user's record in the Users component. The C<user_id> and
C<password> fields are filtered out and cannot be changed through this
method.

=head2 Administrator-Gated Operations

Unlike L</Admin Operations> above, the methods here are enforced by
Concierge itself: each requires its C<$granting_user> (or C<$user>)
argument to be a logged-in, live administrator, re-verified against the
C<administrators> table on every call rather than trusted from a cached
C<$user-E<gt>is_administrator> snapshot. See L</Administrator Tier> for
how administrator status is granted in the first place.

=head3 grant_administrator

    my $result = $concierge->grant_administrator($granting_user, $target_user_id);

Grants administrator status to C<$target_user_id>, which must already
exist as a registered user. C<$granting_user> must be a logged-in,
currently-recognized administrator. Succeeds (without duplicating a row)
if C<$target_user_id> is already an administrator.

=head3 revoke_administrator

    my $result = $concierge->revoke_administrator($granting_user, $target_user_id);

Revokes C<$target_user_id>'s administrator status. C<$granting_user>
must be a logged-in, currently-recognized administrator. Refuses to
revoke the last remaining administrator, so an application can never
lock itself out of its own administrator tier entirely.

=head3 list_user_keys

    my $result = $concierge->list_user_keys($user);
    my @rows = @{ $result->{user_keys} };   # [{user_key, user_id, session_id}, ...]

Read-only. Returns every row of the C<user_keys> mapping. C<$user> must
be a logged-in, currently-recognized administrator. This exposes
Concierge's own cookie-to-identity bookkeeping (not app user data), so
it is deliberately gated by the administrator tier rather than left to
the application the way L</Admin Operations> are.

=head3 list_components

    my $result = $concierge->list_components($user);
    # {
    #   success => 1,
    #   core => {
    #     auth     => { backend_class => 'Concierge::Auth::Pwd',        version => 'v0.5.2'  },
    #     sessions => { backend_class => 'Concierge::Sessions::SQLite', version => 'v0.11.3' },
    #     users    => { backend_class => 'Concierge::Users::SQLite',    version => 'v0.9.4'  },
    #   },
    #   added => {
    #     some_component => {
    #       class => 'Some::Component', version => 'v1.0.0',
    #       state => 'available',   # or 'unavailable' / 'deferred'
    #       optional => 1, defer => 0,
    #       # accessor_name/retry_attempts/retry_delay/min_version/revalidate_after
    #       # appear only if configured for this component
    #     },
    #   },
    # }

Read-only. C<$user> must be a logged-in, currently-recognized
administrator, exactly like L</list_user_keys> above. Reports the three
identity-core components' backend class and installed version, plus
every added component's class, installed version, current per-process
C<state> (C<available>, C<unavailable>, or C<deferred> -- see
L</Additional Components>), and whichever of its declarative
C<components> block settings (C<optional>, C<defer>, C<accessor_name>,
C<retry_attempts>, C<retry_delay>, C<min_version>, C<revalidate_after>)
were actually configured. Added components are keyed by their effective
name (C<accessor_name> if set, otherwise the C<components> block key),
matching how they're actually reached on the concierge object.

Versions come from the same C<UNIVERSAL::VERSION> mechanism C<min_version>
uses (see L</Requiring a minimum component version (min_version)>), so
this works for any component class, not just ones that ship with
Concierge.

B<Deliberately never includes>: C<auth_args> (whatever backend-specific
arguments were passed to C<Concierge::Auth>'s backend -- may include
credentials for backends like LDAP or OAuth) or any added component's
C<payload> (whatever that component's own C<setup()> chose to persist --
Concierge has no visibility into what it contains, and it may include
connection strings or tokens the component never intended anyone but
itself to see). Neither of these is even retained internally for this
method to draw on -- see C<open_desk()>'s own comments on
C<_core_backends>/C<_components_config> for why.

=head2 Password Operations

Initial password registration is handled by C<add_user()>, which sets the
password atomically with user creation. The methods here operate on passwords
for existing users.

=head3 verify_password

    my $result = $concierge->verify_password($user_id, $password);

Checks whether C<$password> is correct for C<$user_id>. Returns
C<< success => 1 >> if the password matches.

Also available directly on a logged-in user object as
C<< $user->verify_password($password) >> -- see L<Concierge::Desk::User>.
The user-object form needs no C<$user_id> argument (it's bound at
construction) and collapses the hashref result to a plain C<1>/C<0>/
C<undef> scalar; C<undef> means the method isn't applicable to that user
(guests and visitors have no Auth-backed identity to check against).

=head3 reset_password

    my $result = $concierge->reset_password($user_id, $new_password);

Sets a new password for an existing user. The application is responsible
for verifying the user's identity before calling this method.

Also available directly on a logged-in user object as
C<< $user->reset_password($new_password) >> -- see
L<Concierge::Desk::User>. Same argument-binding and scalar-collapsing
behavior as C<verify_password> above, except success collapses to C<1>
and any non-success (including inapplicability to guests/visitors)
collapses to C<undef>.

=head1 PARAMETER FILTERS

Concierge uses L<Params::Filter> to enforce data segregation at method
boundaries:

=over 4

=item C<$auth_data_filter> -- extracts only C<user_id> and C<password>

=item C<$user_data_filter> -- extracts everything except C<password>

=item C<$session_data_filter> -- extracts C<user_id> plus non-credential fields

=item C<$user_update_filter> -- excludes C<user_id> and C<password> from updates

=back

These ensure that credentials never leak into user data stores and that
identity fields cannot be changed via update operations.

=head1 EXTENSIBILITY

See L</CONCEPTS> for the ideas behind extensibility, service-layer
guarantees, and orchestration that this section implements.

=head2 Component Substitution

Each identity core component can be replaced with a drop-in alternative as
long as the replacement implements the methods Concierge calls on it.

B<Auth> -- Concierge calls:

    $auth->authenticate($user_id, $credential)
    $auth->is_id_known($user_id)
    $auth->enroll($user_id, $credential, \%opts?)
    $auth->change_credentials($user_id, $new_credential)
    $auth->revoke($user_id)

A substitute backend must implement this contract -- see
L<Concierge::Auth::Base>, which also provides working default
L<Concierge::Auth::Generators> methods (used for visitor/guest
identifiers, independent of authentication) to any backend that
inherits from it; a substitute only needs to override these if it
wants different generation logic.

B<Sessions> -- Concierge calls:

=over 4

=item C<< Concierge::Sessions->new(%args) >> -- constructor; accepts C<storage_dir> and C<backend_class>

=item C<< $sessions->new_session(%args) >> -- returns C<< { success => 1, session => $obj } >>

=item C<< $sessions->get_session($session_id) >> -- returns C<< { success => 1, session => $obj } >>

=item C<< $sessions->delete_session($session_id) >> -- returns C<< { success => 1|0, ... } >>

=item C<< $sessions->cleanup_sessions() >> -- returns C<< { success => 1, deleted_count => N, active => [...] } >>

=back

B<Users> -- Concierge calls:

=over 4

=item C<< Concierge::Users->new($config_file) >> -- constructor

=item C<< $users->register_user(\%data) >> -- returns C<< { success => 1|0, message => '...' } >>

=item C<< $users->get_user($user_id) >> -- returns C<< { success => 1, user => \%data } >>

=item C<< $users->update_user($user_id, \%updates) >> -- returns C<< { success => 1|0, ... } >>

=item C<< $users->delete_user($user_id) >> -- returns C<< { success => 1|0, ... } >>

=item C<< $users->list_users($filter) >> -- returns C<< { success => 1, user_ids => [...] } >>

=back

=head2 Additional Components

Concierge's role for an added component is to assure its availability --
loading it reliably and reporting clearly when it can't be loaded -- not
to intervene in how the component works internally. Beyond the identity
core, a desk can declare additional components -- Organizations, Assets,
Guides, Catalog, etc. -- via a C<components> block passed to
C<< Concierge::Desk::Setup::build_desk() >>:

Any class satisfying this contract qualifies, regardless of where it
comes from -- a module already published on CPAN under its own name,
something built in-house for one application and never published
anywhere, or anything in between. That's the whole mechanism, and it's
sufficient today.

A second, more demanding tier is worth distinguishing from this one: a
C<Concierge::x>-namespaced component, held to the same conventions,
scrutiny, and (eventually) depth of integration as L<Concierge::Auth>,
L<Concierge::Sessions>, and L<Concierge::Users> -- see
L</Future Components> below. That tier is aspirational, not yet
specified, and nothing above requires it; an added component needs only
the plain contract, not C<Concierge::> namespacing, to work.

    my $result = Concierge::Desk::Setup::build_desk({
        base_dir => './desk',
        auth     => { backend => 'pwd' },
        sessions => { backend => 'database' },
        users    => { backend => 'database' },
        components => {
            some_component => {
                class    => 'Some::Component',
                optional => 0,
                dir      => 'some_component',   # optional; resolved like
                                                 # other components' dirs
                # ...any other setup() args for this component...
            },
        },
    });

Each entry is resolved once, B<at build time>: C<build_desk()> creates
the component's storage directory, C<require>s C<class>, calls
C<< my $comp = $class->new() >>, then calls
C<< $comp->setup(\%entry_config) >>. The
hashref C<setup()> returns is persisted verbatim into C<concierge.conf>
as that component's C<payload> -- this is never recomputed at
C<open_desk()>/runtime. A C<setup()> failure always fails the entire
build, regardless of the C<optional> flag.

At C<open_desk()> time, Concierge reads each component's persisted
C<payload> back out of C<concierge.conf>, C<require>s its class, and
calls C<< $class->new($payload) >>:

=over 4

=item *

If C<new()> succeeds, the component is attached at
C<< $concierge->{$name} >>, and a same-named accessor is installed
automatically (e.g., C<< $concierge->some_component >>) if one doesn't
already exist.

=item *

If C<new()> dies and the component is B<not> C<optional>, the exception
propagates uncaught out of C<open_desk()> -- a desk must never open
half-instantiated.

=item *

If C<new()> dies and the component B<is> C<optional>, a
L<Concierge::Desk::UnavailableComponent> stand-in is attached instead,
and the failure is added to this C<open_desk()> call's own C<warnings>
(see L</Return Values>) so the application can notice it immediately,
rather than only discovering it when some later call happens to invoke
one of the component's methods. Any method called on the stand-in
returns C<< { success => 0, message => "Component '$name' unavailable: ..." } >>.

=back

Access the component through the concierge object once the desk is open:

    my $c = Concierge->open_desk($desk_dir)->{concierge};
    my $r = $c->some_component->add_record('acme', \%data);
    unless ($r->{success}) {
        # handles both a genuine failure and an UnavailableComponent
        # substitution identically
    }

By default, a component is attached and reached under its C<components>
block key (C<$name> above). C<accessor_name> overrides this for the
runtime-facing name only -- C<< $concierge->{$accessor_name} >> /
C<< $concierge->$accessor_name >> -- while C<$name> remains what
C<concierge.conf> and build-time messages use to identify the entry.
C<build_desk()> rejects a C<components> block where two entries would
resolve to the same effective name (whether via C<accessor_name> or by
coincidence with another entry's bare C<$name>), since that would
silently clobber one entry's slot with the other's.

=head3 Retrying a flaky load (retry_attempts, retry_delay)

C<retry_attempts> (default C<0>) and C<retry_delay> (seconds between
attempts, default C<0>) let C<open_desk()> try a component's load more
than once before falling back to C<UnavailableComponent> (or croaking,
for a non-optional component). C<retry_attempts> counts I<retries>, not
total attempts: the total number of tries is always
C<< 1 + retry_attempts >>, so C<< retry_attempts => 1 >> means one retry
-- try up to twice -- matching ordinary English rather than an
off-by-one reading. Both are optional and may be omitted entirely;
omitting them reproduces the exact single-attempt behavior from before
this feature existed.

    components => {
        catalog => {
            class          => 'Concierge::Catalog',
            optional       => 1,
            retry_attempts => 2,   # try up to 3 times in total
            retry_delay    => 2,   # seconds between attempts
        },
    },

This applies only to the open-time attempt: a non-C<defer> component's
C<new($payload)> call, or a C<defer> component's tier 2 probe (see
L</Deferred component initialization (defer)> below). It never applies to
tier 3 (a C<defer> component's first real use) -- retrying there would
block every current user's request, not just the one that triggered it,
exactly the blocking-retry hazard L<Concierge::Desk::Component> already
warns C<probe()>/C<new()> authors about.

=head3 Requiring a minimum component version (min_version)

C<min_version> uses Perl's own C<UNIVERSAL::VERSION> mechanism -- it
requires nothing beyond what every component here already does, since
each one declares C<$VERSION> the ordinary way
(C<< package Some::Component vX.Y.Z; >> or C<< our $VERSION = 'vX.Y.Z'; >>).
There is no provision for a maximum or excluded version -- only a floor.

    components => {
        catalog => {
            class       => 'Concierge::Catalog',
            optional    => 1,
            min_version => 'v2.1.0',
        },
    },

The check runs twice, in two different roles:

=over 4

=item *

B<At build time>, unconditionally -- regardless of C<optional> -- right
after the component's bare, build-time C<new()> succeeds. A mismatch
fails the entire build, the same way a C<setup()> failure or a C<defer>
component's tier 1b probe failure does: catch a stale or incompatible
component at a human-attended build, rather than only discovering it
later, unattended, as a silent C<UnavailableComponent> substitution.

=item *

B<At open_desk() time>, subject to C<optional>/C<retry_attempts> like
any other load check -- the installed module could have changed between
build and open.

=back

Since an added component need not live under the C<Concierge::>
namespace or ship from this distribution (see L</Additional Components>
above), C<min_version> works the same way regardless of where the
component actually comes from, as long as it declares C<$VERSION>. A
component that declares no C<$VERSION> at all fails any C<min_version>
check -- Perl's C<UNIVERSAL::VERSION> itself reports this as "does not
define $VERSION--version check failed", not a Concierge-specific error.

=head3 Lazy self-healing (revalidate_after)

C<revalidate_after> (seconds; absent by default, meaning never) lets an
C<UnavailableComponent> stand-in heal itself later in the same process,
without requiring a desk restart. It is deliberately I<lazy>: there is no
background timer and no periodic re-probe. Instead, the stand-in checks
elapsed time only when a method is actually called on it, and only
re-attempts the real build if at least C<revalidate_after> seconds have
passed since the last attempt -- a single cheap comparison otherwise, so
a component called repeatedly while still unavailable is never slowed
down by this feature. Requires C<optional> (enforced at build time, for
the same reason C<defer> does): a required component never reaches the
C<UnavailableComponent> state this has anything to act on.

    components => {
        catalog => {
            class            => 'Concierge::Catalog',
            optional         => 1,
            revalidate_after => 30,   # seconds since the last attempt
        },
    },

A successful re-attempt heals the stand-in I<permanently> for the rest
of the process: the real object is cached internally and every call from
then on, including the one that triggered the heal, delegates straight
to it -- no further revalidation checks, ever, once healed. This mirrors
C<DeferredComponent>'s own cache-after-first-success behavior exactly.
C<revalidate_after> works the same way whether the stand-in came from a
non-C<defer> component's open-time failure or a C<defer> component's
tier 3 first-use failure (see
L</Deferred component initialization (defer)> below) -- both ultimately
become an C<UnavailableComponent>, and both carry C<revalidate_after>
through to it if configured.

This is purely self-healing from the application's own point of view:
nothing is pushed to it proactively when a component recovers (or stops
working). See L<Concierge::Desk::Component/FORWARD REFERENCE:
AVAILABILITY-CHANGE CALLBACKS> for a not-yet-built idea in that
direction, and L<Concierge::Desk::UnavailableComponent> for the full
mechanism.

A component only needs to satisfy the duck-typed contract documented in
L<Concierge::Desk::Component> -- there is no C<isa> check anywhere in
this mechanism. A component whose job is per-record CRUD is responsible
for its own CRUD methods; Concierge does not standardize or scaffold
them.

Sessions, Auth, and Users are not wired through this generic mechanism --
they remain hardcoded core affordances, loaded unconditionally by
C<open_desk()> as described above. The C<components> block is only for
components genuinely additional to that identity core.

=head3 Deferred component initialization (defer)

C<< defer => 1 >> postpones a component's real, potentially expensive
C<new($payload)> call until the component's first actual use, instead of
paying that cost for every process that opens the desk regardless of
whether the component is ever called. This is an opt-in escape valve, not
a new default -- reach for it only when a specific component's own
startup (a network database, an external API handshake) has demonstrated
it's a problem in practice.

    components => {
        reports => {
            class    => 'Concierge::Reports',
            defer    => 1,     # defer new() until first real use
            optional => 1,     # REQUIRED to be true whenever defer is true
        },
    },

C<defer> B<forces> C<optional>: C<build_desk()> rejects
C<< defer => 1, optional => 0 >>. This preserves Concierge's guarantee
that, once a desk is open, its API methods are never fatal to the
application -- a required-and-deferred component's eventual failure would
happen mid-process, potentially while other users are already being
served, which C<croak>ing would violate.

Three checks apply to a C<defer> component, in addition to the ordinary
build-time C<setup()> check every component gets:

=over 4

=item * B<Build-time probe (tier 1b).> Immediately after C<setup()>
succeeds, C<build_desk()> runs the same cheap reachability check tier 2
will later run (the component's own C<probe()> class method if it has
one, otherwise a default require-only check -- see
L<Concierge::Desk::Component/PROBING>). This check is B<unconditionally
build-fatal>, regardless of C<optional> -- deliberately, to catch a
broken probe or an unrequireable class at a human-attended build, rather
than only discovering it later, unattended, as a silent
C<UnavailableComponent> substitution.

=item * B<Open-time revalidation (tier 2).> C<open_desk()> runs the same
probe-or-default check again, on every process start. A passing probe
installs a L<Concierge::Desk::DeferredComponent> stand-in in place of the
real component. A failing probe resolves immediately to
L<Concierge::Desk::UnavailableComponent>, exactly like any other optional
component failure -- since C<defer> always implies C<optional>, this is
never open-fatal.

=item * B<First real use (tier 3).> The C<DeferredComponent> stand-in
defers the actual C<new($payload)> call until the first method is
actually called on it, then caches the result (or, on failure, an
C<UnavailableComponent> stand-in) and delegates every subsequent call to
it. By default, a tier 3 failure is permanent for the life of the
process -- Concierge never retries a failed deferred build on its own,
matching the existing C<UnavailableComponent> precedent. If
C<revalidate_after> was configured for this component, it carries
through to that internal C<UnavailableComponent> stand-in, so a later
call may still lazily heal -- see L</Lazy self-healing
(revalidate_after)> above.

=back

Concierge never enforces a timeout around a component's C<probe()> or
C<new()>, at any tier. If a component's own startup can hang or block, its
author is expected to self-enforce a reasonable C<$max_wait_for_load>
inside its own C<probe()>/C<new()>. This matters especially for C<defer>:
Concierge runs single-process with cooperative concurrency, so a blocking
sleep-and-retry loop inside a component's C<probe()> or C<new()> stalls
the entire application for every current user, not just the caller that
triggered it -- and a tier 3 (first-use) stall is worse than a tier
1b/2 (build/open-time) one, since it can happen mid-process, while other
users' requests are in flight.

=head2 Future Components

No component has been published at the C<Concierge::x> tier described in
L</Additional Components> -- reaching the same depth of integration as
the identity-core components turned out to be a harder design problem
than it first appears, and nothing attempted so far has been worth
publishing. The following illustrate the kinds of components the
C<Concierge::> namespace is suited for, once that tier is designed.
These are not roadmap commitments -- they are examples of what the
pattern enables:

=over 4

=item * C<Concierge::Organizations> -- organization or tenant records (e.g. multi-tenancy: users belonging to organizations)

=item * C<Concierge::Assets> -- files, images, or other owned resources

=item * C<Concierge::Guides> -- role and permission records

=item * C<Concierge::Catalog> -- product or content records

=item * C<Concierge::Calendar> -- event and booking records

=back

=head2 The backend_class Pattern

L<Concierge::Auth>, L<Concierge::Sessions>, and L<Concierge::Users> each
support multiple interchangeable storage/backend implementations of
their own (e.g. Auth's password vs. future LDAP/OAuth backends,
Sessions' database vs. file backends, Users' database/file/YAML
backends). All three follow the same convention: the component itself
accepts only C<backend_class>, an already-resolved, fully-qualified
class name, and never guesses a class from a short friendly name --
that resolution happens one layer up, in L<Concierge::Desk::Setup>'s
internal per-component catalogs (C<%AUTH_BACKENDS>,
C<%SESSIONS_BACKENDS>, C<%USERS_BACKENDS>), which map a desk config's
friendly C<backend> name (C<'pwd'>, C<'database'>, C<'yaml'>, etc.) to
its class and any settings that backend requires.

A new component with multiple interchangeable backend implementations
of its own should adopt this same C<backend_class> convention: accept
only a fully-qualified class name at the component layer, and leave
friendly-name-to-class resolution to whatever builds the desk config
around it.

=head2 Contributing

If you build a component that might be useful to others, contributions to the
C<Concierge::> namespace on CPAN are welcome.  The conventions to follow are:
satisfy the duck-typed contract in L<Concierge::Desk::Component>, use the
C<{ success => 1|0, message => '...' }> return convention, accept a desk
config block via C<setup()>, and include comprehensive tests and POD.
Open an issue or pull request at L<https://github.com/bwva/Concierge> to
discuss before publishing.

=head1 SEE ALSO

L<Concierge::Desk::Setup> -- desk creation and configuration

L<Concierge::Desk::User> -- user objects returned by lifecycle methods

L<Concierge::Desk::Component> -- contract documentation for additional components

L<Concierge::Desk::UnavailableComponent> -- stand-in for a failed optional component

L<Concierge::Auth>, L<Concierge::Sessions>, L<Concierge::Users> -- identity core component modules

=head1 AUTHOR

Bruce Van Allen <bva@cruzio.com>

=head1 LICENSE

This module is free software; you can redistribute it and/or modify it
under the terms of the Artistic License 2.0.

=cut
