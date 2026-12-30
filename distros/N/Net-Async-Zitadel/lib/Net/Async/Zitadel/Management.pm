package Net::Async::Zitadel::Management;

# ABSTRACT: Async client for Zitadel Management API v1

use Moo;
use JSON::MaybeXS qw(encode_json decode_json JSON);
use HTTP::Request;
use MIME::Base64 qw(encode_base64);
use URI;
use URI::Escape qw(uri_escape_utf8);
use Future;
use Net::Async::Zitadel::Error;
use Net::Async::Zitadel::ErrorText ();
use namespace::clean;

our $VERSION = '0.002';

has base_url => (
    is       => 'ro',
    required => 1,
);

has token => (
    is       => 'ro',
    required => 1,
);

has http => (
    is       => 'ro',
    required => 1,
    doc      => 'Net::Async::HTTP instance (shared from parent)',
);

has _api_base => (
    is      => 'lazy',
    builder => sub {
        my $base = $_[0]->base_url;
        $base =~ s{/+$}{};
        "$base/management/v1";
    },
);

sub BUILD {
    my $self = shift;
    die Net::Async::Zitadel::Error::Validation->new(
        message => 'base_url must not be empty',
    ) unless length $self->base_url;
}

sub _require { die Net::Async::Zitadel::Error::Validation->new(message => $_[0]) }

# --- Generic async request methods ---

sub _request_f {
    my ($self, $method, $path, $body) = @_;

    my $url = $self->_api_base . $path;
    my $req = HTTP::Request->new($method => $url);
    $req->header(Authorization => 'Bearer ' . $self->token);
    $req->header(Accept        => 'application/json');

    if ($body) {
        $req->header('Content-Type' => 'application/json');
        $req->content(encode_json($body));
    }

    # max_redirects => 0: the token and the body are for base_url alone, also
    # with an http client that follows redirects.
    return $self->http->do_request(request => $req, max_redirects => 0)->else(sub {
        my ($reason, $category, $response) = @_;
        # An http client with fail_on_error fails the Future for an answer of
        # the server too; that one is handled like any other answer.
        return Future->done($response)
            if ($category // '') eq 'http' && $response && !$response->is_success;
        return Future->fail(Net::Async::Zitadel::Error::Network->new(
            message => 'API request failed: ' . $reason,
        ));
    })->then(sub {
        my ($response) = @_;
        if ($response->status_line =~ /\A3/) {
            my $note = Net::Async::Zitadel::ErrorText::redirect_note($response, $url);
            return Future->fail(Net::Async::Zitadel::Error::API->new(
                message     => 'API error: ' . $response->status_line . ", $note",
                http_status => $response->status_line,
                api_message => $note,
            ));
        }
        my $content = $response->decoded_content;
        my ($data, $json_error);
        if (defined $content && length $content) {
            eval { $data = decode_json($content); 1 } or $json_error = 1;
        }

        unless ($response->is_success) {
            # What the client sent in secret must not come back in an error; redact
            # before shortening, so that no part of a secret survives the cut.
            my @secrets = ($self->token, Net::Async::Zitadel::ErrorText::body_secrets($body));
            my $api_msg;
            if (ref $data eq 'HASH' && $data->{message}) {
                $api_msg = Net::Async::Zitadel::ErrorText::redact($data->{message}, @secrets);
            }
            elsif ($json_error) {
                $api_msg = _shorten(Net::Async::Zitadel::ErrorText::redact($content, @secrets));
            }
            my $msg = 'API error: ' . $response->status_line;
            $msg .= " - $api_msg" if $api_msg;
            return Future->fail(Net::Async::Zitadel::Error::API->new(
                message     => $msg,
                http_status => $response->status_line,
                api_message => $api_msg,
            ));
        }

        # A 2xx body that is not JSON - the page of a proxy, a wrong base_url -
        # is a fault of the server. No body is {}.
        if ($json_error) {
            my $summary = Net::Async::Zitadel::ErrorText::summary($response, $content);
            return Future->fail(Net::Async::Zitadel::Error::API->new(
                message     => 'API response is not valid JSON: ' . $summary,
                http_status => $response->status_line,
                api_message => $summary,
            ));
        }

        return Future->done($data // {});
    });
}

# The start of a body that is not JSON, for an error message.
sub _shorten {
    my ($body) = @_;
    return $body if length $body <= 200;
    return substr($body, 0, 200) . '...';
}

sub _get_f    { $_[0]->_request_f('GET',    $_[1]) }
sub _post_f   { $_[0]->_request_f('POST',   $_[1], $_[2]) }
sub _put_f    { $_[0]->_request_f('PUT',    $_[1], $_[2]) }
sub _delete_f { $_[0]->_request_f('DELETE', $_[1]) }

# The characters that stay as they are in a path segment: the unreserved
# ones of RFC 3986 plus '*', a sub-delimiter that RFC 3986 allows in a path
# segment as it is. The same set as in WWW::Zitadel::Management.
my $PATH_SAFE = '^A-Za-z0-9\-._~*';

# Every value that is interpolated into the path goes through here. The
# import of URI::Escape is needed for the module to be loaded -
# namespace::clean removes the alias, so the call is fully qualified.
sub _esc {
    my ($self, $segment) = @_;
    # "." and ".." cannot be sent as data: the client passes them on as they
    # are, and many servers and proxies resolve "%2E%2E" all the same.
    _require('path segment must not be "." or ".."')
        if $segment eq '.' || $segment eq '..';
    return URI::Escape::uri_escape_utf8($segment, $PATH_SAFE);
}

# --- Users ---

sub list_users_f {
    my ($self, %args) = @_;
    $self->_post_f('/users/_search', {
        query => {
            offset => $args{offset} // 0,
            limit  => $args{limit}  // 100,
            asc    => $args{asc}    // JSON->true,
        },
        $args{queries} ? (queries => $args{queries}) : (),
    });
}

sub get_user_f {
    my ($self, $user_id) = @_;
    $user_id or _require('user_id required');
    $self->_get_f("/users/" . $self->_esc($user_id));
}

sub create_human_user_f {
    my ($self, %args) = @_;
    $self->_post_f('/users/human', {
        userName => $args{user_name}  // _require('user_name required'),
        profile  => {
            firstName   => $args{first_name}   // _require('first_name required'),
            lastName    => $args{last_name}    // _require('last_name required'),
            displayName => $args{display_name} // "$args{first_name} $args{last_name}",
            $args{nick_name}          ? (nickName          => $args{nick_name})          : (),
            $args{preferred_language} ? (preferredLanguage => $args{preferred_language}) : (),
        },
        email => {
            email           => $args{email} // _require('email required'),
            isEmailVerified => $args{email_verified} // JSON->false,
        },
        $args{phone} ? (phone => {
            phone           => $args{phone},
            isPhoneVerified => $args{phone_verified} // JSON->false,
        }) : (),
        $args{password} ? (password => $args{password}) : (),
    });
}

sub update_user_f {
    my ($self, $user_id, %args) = @_;
    $user_id or _require('user_id required');
    $self->_put_f("/users/" . $self->_esc($user_id) . "/profile", {
        $args{first_name}   ? (firstName   => $args{first_name})   : (),
        $args{last_name}    ? (lastName    => $args{last_name})    : (),
        $args{display_name} ? (displayName => $args{display_name}) : (),
        $args{nick_name}    ? (nickName    => $args{nick_name})    : (),
    });
}

sub deactivate_user_f {
    my ($self, $user_id) = @_;
    $user_id or _require('user_id required');
    $self->_post_f("/users/" . $self->_esc($user_id) . "/_deactivate", {});
}

sub reactivate_user_f {
    my ($self, $user_id) = @_;
    $user_id or _require('user_id required');
    $self->_post_f("/users/" . $self->_esc($user_id) . "/_reactivate", {});
}

sub lock_user_f {
    my ($self, $user_id) = @_;
    $user_id or _require('user_id required');
    $self->_post_f("/users/" . $self->_esc($user_id) . "/_lock", {});
}

sub unlock_user_f {
    my ($self, $user_id) = @_;
    $user_id or _require('user_id required');
    $self->_post_f("/users/" . $self->_esc($user_id) . "/_unlock", {});
}

sub delete_user_f {
    my ($self, $user_id) = @_;
    $user_id or _require('user_id required');
    $self->_delete_f("/users/" . $self->_esc($user_id));
}

# --- Service / machine users ---

sub create_service_user_f {
    my ($self, %args) = @_;
    $self->_post_f('/users/machine', {
        userName    => $args{user_name} // _require('user_name required'),
        name        => $args{name}      // _require('name required'),
        $args{description} ? (description => $args{description}) : (),
    });
}

sub list_service_users_f {
    my ($self, %args) = @_;
    $self->_post_f('/users/_search', {
        query => {
            offset => $args{offset} // 0,
            limit  => $args{limit}  // 100,
            asc    => $args{asc}    // JSON->true,
        },
        queries => [
            { typeQuery => { type => 'TYPE_MACHINE' } },
            @{ $args{queries} // [] },
        ],
    });
}

sub get_service_user_f {
    my ($self, $user_id) = @_;
    $user_id or _require('user_id required');
    $self->_get_f("/users/" . $self->_esc($user_id));
}

sub delete_service_user_f {
    my ($self, $user_id) = @_;
    $user_id or _require('user_id required');
    $self->_delete_f("/users/" . $self->_esc($user_id));
}

# --- Machine keys (JWT auth for service users) ---

sub add_machine_key_f {
    my ($self, $user_id, %args) = @_;
    $user_id or _require('user_id required');
    $self->_post_f("/users/" . $self->_esc($user_id) . "/keys", {
        type => $args{type} // 'KEY_TYPE_JSON',
        $args{expiration_date} ? (expirationDate => $args{expiration_date}) : (),
    });
}

sub list_machine_keys_f {
    my ($self, $user_id, %args) = @_;
    $user_id or _require('user_id required');
    $self->_post_f("/users/" . $self->_esc($user_id) . "/keys/_search", {
        query => {
            offset => $args{offset} // 0,
            limit  => $args{limit}  // 100,
        },
    });
}

sub remove_machine_key_f {
    my ($self, $user_id, $key_id) = @_;
    $user_id or _require('user_id required');
    $key_id  or _require('key_id required');
    $self->_delete_f("/users/" . $self->_esc($user_id) . "/keys/" . $self->_esc($key_id));
}

# --- Password management ---

sub set_password_f {
    my ($self, $user_id, %args) = @_;
    $user_id or _require('user_id required');
    $self->_post_f("/users/" . $self->_esc($user_id) . "/password", {
        password        => $args{password} // _require('password required'),
        $args{change_required} ? (changeRequired => $args{change_required}) : (),
    });
}

sub request_password_reset_f {
    my ($self, $user_id) = @_;
    $user_id or _require('user_id required');
    $self->_post_f("/users/" . $self->_esc($user_id) . "/_reset_password", {});
}

sub resend_email_verification_f {
    my ($self, $user_id) = @_;
    $user_id or _require('user_id required');
    $self->_post_f("/users/" . $self->_esc($user_id) . "/email/_resend_verification", {});
}

# --- User metadata ---

sub set_user_metadata_f {
    my ($self, $user_id, $key, $value) = @_;
    $user_id       or _require('user_id required');
    (defined $key && length $key) or _require('key required');
    defined $value or _require('value required');
    $self->_post_f("/users/" . $self->_esc($user_id) . "/metadata/" . $self->_esc($key), {
        value => encode_base64($value, ''),
    });
}

sub get_user_metadata_f {
    my ($self, $user_id, $key) = @_;
    $user_id or _require('user_id required');
    (defined $key && length $key) or _require('key required');
    $self->_get_f("/users/" . $self->_esc($user_id) . "/metadata/" . $self->_esc($key));
}

sub list_user_metadata_f {
    my ($self, $user_id, %args) = @_;
    $user_id or _require('user_id required');
    $self->_post_f("/users/" . $self->_esc($user_id) . "/metadata/_search", {
        query => {
            offset => $args{offset} // 0,
            limit  => $args{limit}  // 100,
        },
    });
}

# --- Projects ---

sub list_projects_f {
    my ($self, %args) = @_;
    $self->_post_f('/projects/_search', {
        query => {
            offset => $args{offset} // 0,
            limit  => $args{limit}  // 100,
        },
        $args{queries} ? (queries => $args{queries}) : (),
    });
}

sub get_project_f {
    my ($self, $project_id) = @_;
    $project_id or _require('project_id required');
    $self->_get_f("/projects/" . $self->_esc($project_id));
}

sub create_project_f {
    my ($self, %args) = @_;
    $self->_post_f('/projects', {
        name => $args{name} // _require('name required'),
        $args{project_role_assertion}   ? (projectRoleAssertion   => $args{project_role_assertion})   : (),
        $args{project_role_check}       ? (projectRoleCheck       => $args{project_role_check})       : (),
        $args{has_project_check}        ? (hasProjectCheck        => $args{has_project_check})        : (),
        $args{private_labeling_setting} ? (privateLabelingSetting => $args{private_labeling_setting}) : (),
    });
}

sub update_project_f {
    my ($self, $project_id, %args) = @_;
    $project_id or _require('project_id required');
    $self->_put_f("/projects/" . $self->_esc($project_id), {
        name => $args{name} // _require('name required'),
        $args{project_role_assertion}   ? (projectRoleAssertion   => $args{project_role_assertion})   : (),
        $args{project_role_check}       ? (projectRoleCheck       => $args{project_role_check})       : (),
        $args{has_project_check}        ? (hasProjectCheck        => $args{has_project_check})        : (),
        $args{private_labeling_setting} ? (privateLabelingSetting => $args{private_labeling_setting}) : (),
    });
}

sub delete_project_f {
    my ($self, $project_id) = @_;
    $project_id or _require('project_id required');
    $self->_delete_f("/projects/" . $self->_esc($project_id));
}

# --- Applications (OIDC) ---

sub list_apps_f {
    my ($self, $project_id, %args) = @_;
    $project_id or _require('project_id required');
    $self->_post_f("/projects/" . $self->_esc($project_id) . "/apps/_search", {
        query => {
            offset => $args{offset} // 0,
            limit  => $args{limit}  // 100,
        },
        $args{queries} ? (queries => $args{queries}) : (),
    });
}

sub get_app_f {
    my ($self, $project_id, $app_id) = @_;
    $project_id or _require('project_id required');
    $app_id     or _require('app_id required');
    $self->_get_f("/projects/" . $self->_esc($project_id) . "/apps/" . $self->_esc($app_id));
}

sub create_oidc_app_f {
    my ($self, $project_id, %args) = @_;
    $project_id or _require('project_id required');
    $self->_post_f("/projects/" . $self->_esc($project_id) . "/apps/oidc", {
        name                  => $args{name}          // _require('name required'),
        redirectUris          => $args{redirect_uris} // _require('redirect_uris required'),
        responseTypes         => $args{response_types} // ['OIDC_RESPONSE_TYPE_CODE'],
        grantTypes            => $args{grant_types}    // ['OIDC_GRANT_TYPE_AUTHORIZATION_CODE'],
        appType               => $args{app_type}       // 'OIDC_APP_TYPE_WEB',
        authMethodType        => $args{auth_method}    // 'OIDC_AUTH_METHOD_TYPE_BASIC',
        $args{post_logout_uris}        ? (postLogoutRedirectUris => $args{post_logout_uris})        : (),
        $args{dev_mode}                ? (devMode                => $args{dev_mode})                : (),
        $args{access_token_type}       ? (accessTokenType        => $args{access_token_type})       : (),
        $args{id_token_role_assertion} ? (idTokenRoleAssertion   => $args{id_token_role_assertion}) : (),
        $args{additional_origins}      ? (additionalOrigins      => $args{additional_origins})      : (),
    });
}

sub update_oidc_app_f {
    my ($self, $project_id, $app_id, %args) = @_;
    $project_id or _require('project_id required');
    $app_id     or _require('app_id required');
    $self->_put_f("/projects/" . $self->_esc($project_id) . "/apps/" . $self->_esc($app_id) . "/oidc_config", {
        $args{redirect_uris}           ? (redirectUris            => $args{redirect_uris})           : (),
        $args{response_types}          ? (responseTypes           => $args{response_types})          : (),
        $args{grant_types}             ? (grantTypes              => $args{grant_types})             : (),
        $args{app_type}                ? (appType                 => $args{app_type})                : (),
        $args{auth_method}             ? (authMethodType          => $args{auth_method})             : (),
        $args{post_logout_uris}        ? (postLogoutRedirectUris  => $args{post_logout_uris})        : (),
        $args{dev_mode}                ? (devMode                 => $args{dev_mode})                : (),
        $args{access_token_type}       ? (accessTokenType         => $args{access_token_type})       : (),
        $args{id_token_role_assertion} ? (idTokenRoleAssertion    => $args{id_token_role_assertion}) : (),
        $args{additional_origins}      ? (additionalOrigins       => $args{additional_origins})      : (),
    });
}

sub delete_app_f {
    my ($self, $project_id, $app_id) = @_;
    $project_id or _require('project_id required');
    $app_id     or _require('app_id required');
    $self->_delete_f("/projects/" . $self->_esc($project_id) . "/apps/" . $self->_esc($app_id));
}

sub create_saml_app_f {
    my ($self, $project_id, %args) = @_;
    $project_id or _require('project_id required');
    my %body = (
        name => $args{name} // _require('name required'),
    );
    if (defined $args{metadata_xml}) {
        $body{metadataXml} = encode_base64($args{metadata_xml}, '');
    } elsif (defined $args{metadata_url}) {
        $body{metadataUrl} = $args{metadata_url};
    } else {
        _require('metadata_xml or metadata_url required');
    }
    $body{loginVersion} = $args{login_version} if $args{login_version};
    $self->_post_f("/projects/" . $self->_esc($project_id) . "/apps/saml", \%body);
}

sub update_saml_app_f {
    my ($self, $project_id, $app_id, %args) = @_;
    $project_id or _require('project_id required');
    $app_id     or _require('app_id required');
    my %body;
    if (defined $args{metadata_xml}) {
        $body{metadataXml} = encode_base64($args{metadata_xml}, '');
    } elsif (defined $args{metadata_url}) {
        $body{metadataUrl} = $args{metadata_url};
    } else {
        _require('metadata_xml or metadata_url required');
    }
    $body{loginVersion} = $args{login_version} if $args{login_version};
    $self->_put_f("/projects/" . $self->_esc($project_id) . "/apps/" . $self->_esc($app_id) . "/saml_config", \%body);
}

sub create_api_app_f {
    my ($self, $project_id, %args) = @_;
    $project_id or _require('project_id required');
    $self->_post_f("/projects/" . $self->_esc($project_id) . "/apps/api", {
        name => $args{name} // _require('name required'),
        $args{auth_method} ? (authMethodType => $args{auth_method}) : (),
    });
}

# --- Organizations ---

sub get_org_f {
    my ($self) = @_;
    $self->_get_f('/orgs/me');
}

sub create_org_f {
    my ($self, %args) = @_;
    $self->_post_f('/orgs', {
        name => $args{name} // _require('name required'),
    });
}

sub list_orgs_f {
    my ($self, %args) = @_;
    $self->_post_f('/orgs/_search', {
        query => {
            offset => $args{offset} // 0,
            limit  => $args{limit}  // 100,
        },
        $args{queries} ? (queries => $args{queries}) : (),
    });
}

sub update_org_f {
    my ($self, %args) = @_;
    $self->_put_f('/orgs/me', {
        name => $args{name} // _require('name required'),
    });
}

sub deactivate_org_f {
    my ($self) = @_;
    $self->_post_f('/orgs/me/_deactivate', {});
}

sub reactivate_org_f {
    my ($self) = @_;
    $self->_post_f('/orgs/me/_reactivate', {});
}

sub add_org_domain_f {
    my ($self, $domain) = @_;
    $domain or _require('domain required');
    $self->_post_f('/orgs/me/domains', { domain => $domain });
}

sub generate_org_domain_validation_f {
    my ($self, $domain, %args) = @_;
    $domain or _require('domain required');
    $self->_post_f("/orgs/me/domains/" . $self->_esc($domain) . "/validation/_generate", {
        type => $args{type} // _require('type required'),
    });
}

sub validate_org_domain_f {
    my ($self, $domain) = @_;
    $domain or _require('domain required');
    $self->_post_f("/orgs/me/domains/" . $self->_esc($domain) . "/validation/_validate", {});
}

sub set_primary_org_domain_f {
    my ($self, $domain) = @_;
    $domain or _require('domain required');
    $self->_post_f("/orgs/me/domains/" . $self->_esc($domain) . "/_set_primary", {});
}

sub list_org_domains_f {
    my ($self, %args) = @_;
    $self->_post_f('/orgs/me/domains/_search', {
        query => {
            offset => $args{offset} // 0,
            limit  => $args{limit}  // 100,
        },
        $args{queries} ? (queries => $args{queries}) : (),
    });
}

sub remove_org_domain_f {
    my ($self, $domain) = @_;
    $domain or _require('domain required');
    $self->_delete_f("/orgs/me/domains/" . $self->_esc($domain));
}

# --- Roles ---

sub add_project_role_f {
    my ($self, $project_id, %args) = @_;
    $project_id or _require('project_id required');
    $self->_post_f("/projects/" . $self->_esc($project_id) . "/roles", {
        roleKey     => $args{role_key} // _require('role_key required'),
        displayName => $args{display_name} // $args{role_key},
        $args{group} ? (group => $args{group}) : (),
    });
}

sub list_project_roles_f {
    my ($self, $project_id, %args) = @_;
    $project_id or _require('project_id required');
    $self->_post_f("/projects/" . $self->_esc($project_id) . "/roles/_search", {
        query => {
            offset => $args{offset} // 0,
            limit  => $args{limit}  // 100,
        },
        $args{queries} ? (queries => $args{queries}) : (),
    });
}

sub update_project_role_f {
    my ($self, $project_id, $role_key, %args) = @_;
    $project_id or _require('project_id required');
    $role_key   or _require('role_key required');
    $self->_put_f("/projects/" . $self->_esc($project_id) . "/roles/" . $self->_esc($role_key), {
        displayName => $args{display_name} // _require('display_name required'),
        $args{group} ? (group => $args{group}) : (),
    });
}

sub remove_project_role_f {
    my ($self, $project_id, $role_key) = @_;
    $project_id or _require('project_id required');
    $role_key   or _require('role_key required');
    $self->_delete_f("/projects/" . $self->_esc($project_id) . "/roles/" . $self->_esc($role_key));
}

# --- User Grants (role assignments) ---

sub create_user_grant_f {
    my ($self, %args) = @_;
    my $user_id = $args{user_id} // _require('user_id required');
    $self->_post_f("/users/" . $self->_esc($user_id) . "/grants", {
        projectId => $args{project_id} // _require('project_id required'),
        roleKeys  => $args{role_keys}  // _require('role_keys required'),
    });
}

sub list_user_grants_f {
    my ($self, %args) = @_;
    $self->_post_f('/users/grants/_search', {
        query => {
            offset => $args{offset} // 0,
            limit  => $args{limit}  // 100,
        },
        $args{queries} ? (queries => $args{queries}) : (),
    });
}

sub update_user_grant_f {
    my ($self, $user_id, $grant_id, %args) = @_;
    $user_id  or _require('user_id required');
    $grant_id or _require('grant_id required');
    $self->_put_f("/users/" . $self->_esc($user_id) . "/grants/" . $self->_esc($grant_id), {
        $args{role_keys} ? (roleKeys => $args{role_keys}) : (),
    });
}

sub deactivate_user_grant_f {
    my ($self, $user_id, $grant_id) = @_;
    $user_id  or _require('user_id required');
    $grant_id or _require('grant_id required');
    $self->_post_f("/users/" . $self->_esc($user_id) . "/grants/" . $self->_esc($grant_id) . "/_deactivate", {});
}

sub reactivate_user_grant_f {
    my ($self, $user_id, $grant_id) = @_;
    $user_id  or _require('user_id required');
    $grant_id or _require('grant_id required');
    $self->_post_f("/users/" . $self->_esc($user_id) . "/grants/" . $self->_esc($grant_id) . "/_reactivate", {});
}

sub delete_user_grant_f {
    my ($self, $user_id, $grant_id) = @_;
    $user_id  or _require('user_id required');
    $grant_id or _require('grant_id required');
    $self->_delete_f("/users/" . $self->_esc($user_id) . "/grants/" . $self->_esc($grant_id));
}

# --- Identity Providers (IDPs) ---

sub list_idps_f {
    my ($self, %args) = @_;
    $self->_post_f('/idps/_search', {
        query => {
            offset => $args{offset} // 0,
            limit  => $args{limit}  // 100,
        },
        $args{queries} ? (queries => $args{queries}) : (),
    });
}

sub get_idp_f {
    my ($self, $idp_id) = @_;
    $idp_id or _require('idp_id required');
    $self->_get_f("/idps/" . $self->_esc($idp_id));
}

sub create_oidc_idp_f {
    my ($self, %args) = @_;
    $self->_post_f('/idps/oidc', {
        name         => $args{name}          // _require('name required'),
        clientId     => $args{client_id}     // _require('client_id required'),
        clientSecret => $args{client_secret} // _require('client_secret required'),
        issuer       => $args{issuer}        // _require('issuer required'),
        scopes       => $args{scopes}        // ['openid', 'profile', 'email'],
        $args{display_name_mapping} ? (displayNameMapping => $args{display_name_mapping}) : (),
        $args{username_mapping}     ? (usernameMapping    => $args{username_mapping})     : (),
        $args{auto_register}        ? (autoRegister       => $args{auto_register})        : (),
    });
}

sub create_jwt_idp_f {
    my ($self, %args) = @_;
    $self->_post_f('/idps/generic_jwt', {
        name         => $args{name}         // _require('name required'),
        issuer       => $args{issuer}       // _require('issuer required'),
        jwtEndpoint  => $args{jwt_endpoint}  // _require('jwt_endpoint required'),
        keysEndpoint => $args{keys_endpoint} // _require('keys_endpoint required'),
        headerName   => $args{header_name}   // _require('header_name required'),
        $args{audience}         ? (audience        => $args{audience})         : (),
        $args{provider_options} ? (providerOptions => $args{provider_options}) : (),
    });
}

sub create_google_idp_f {
    my ($self, %args) = @_;
    $self->_post_f('/idps/google', {
        $args{name}             ? (name            => $args{name})             : (),
        clientId     => $args{client_id}     // _require('client_id required'),
        clientSecret => $args{client_secret} // _require('client_secret required'),
        $args{scopes}           ? (scopes          => $args{scopes})           : (),
        $args{provider_options} ? (providerOptions => $args{provider_options}) : (),
    });
}

sub create_azuread_idp_f {
    my ($self, %args) = @_;
    my %body = (
        name         => $args{name}         // _require('name required'),
        clientId     => $args{client_id}     // _require('client_id required'),
        clientSecret => $args{client_secret} // _require('client_secret required'),
        $args{email_verified}   ? (emailVerified  => $args{email_verified})   : (),
        $args{scopes}           ? (scopes         => $args{scopes})           : (),
        $args{provider_options} ? (providerOptions => $args{provider_options}) : (),
    );
    if ($args{tenant}) {
        $body{tenant} = $args{tenant};
    } elsif (defined $args{tenant_id}) {
        $body{tenant} = { tenantId => $args{tenant_id} };
    } elsif (defined $args{tenant_type}) {
        $body{tenant} = { tenantType => $args{tenant_type} };
    }
    $self->_post_f('/idps/azure', \%body);
}

sub create_github_idp_f {
    my ($self, %args) = @_;
    $self->_post_f('/idps/github', {
        $args{name}             ? (name            => $args{name})             : (),
        clientId     => $args{client_id}     // _require('client_id required'),
        clientSecret => $args{client_secret} // _require('client_secret required'),
        $args{scopes}           ? (scopes          => $args{scopes})           : (),
        $args{provider_options} ? (providerOptions => $args{provider_options}) : (),
    });
}

sub create_github_enterprise_idp_f {
    my ($self, %args) = @_;
    $self->_post_f('/idps/github_es', {
        clientId            => $args{client_id}            // _require('client_id required'),
        name                => $args{name}                 // _require('name required'),
        clientSecret        => $args{client_secret}        // _require('client_secret required'),
        authorizationEndpoint => $args{authorization_endpoint} // _require('authorization_endpoint required'),
        tokenEndpoint       => $args{token_endpoint}       // _require('token_endpoint required'),
        userEndpoint        => $args{user_endpoint}         // _require('user_endpoint required'),
        $args{scopes}           ? (scopes          => $args{scopes})           : (),
        $args{provider_options} ? (providerOptions => $args{provider_options}) : (),
    });
}

sub create_gitlab_idp_f {
    my ($self, %args) = @_;
    $self->_post_f('/idps/gitlab', {
        $args{name}             ? (name            => $args{name})             : (),
        clientId     => $args{client_id}     // _require('client_id required'),
        clientSecret => $args{client_secret} // _require('client_secret required'),
        $args{scopes}           ? (scopes          => $args{scopes})           : (),
        $args{provider_options} ? (providerOptions => $args{provider_options}) : (),
    });
}

sub create_gitlab_self_hosted_idp_f {
    my ($self, %args) = @_;
    $self->_post_f('/idps/gitlab_self_hosted', {
        issuer       => $args{issuer}       // _require('issuer required'),
        name         => $args{name}         // _require('name required'),
        clientId     => $args{client_id}     // _require('client_id required'),
        clientSecret => $args{client_secret} // _require('client_secret required'),
        $args{scopes}           ? (scopes          => $args{scopes})           : (),
        $args{provider_options} ? (providerOptions => $args{provider_options}) : (),
    });
}

sub create_apple_idp_f {
    my ($self, %args) = @_;
    $self->_post_f('/idps/apple', {
        $args{name}             ? (name            => $args{name})             : (),
        clientId     => $args{client_id}     // _require('client_id required'),
        teamId       => $args{team_id}       // _require('team_id required'),
        keyId        => $args{key_id}        // _require('key_id required'),
        privateKey   => encode_base64($args{private_key} // _require('private_key required'), ''),
        $args{scopes}           ? (scopes          => $args{scopes})           : (),
        $args{provider_options} ? (providerOptions => $args{provider_options}) : (),
    });
}

sub create_ldap_idp_f {
    my ($self, %args) = @_;
    $self->_post_f('/idps/ldap', {
        name               => $args{name}                 // _require('name required'),
        servers            => $args{servers}              // _require('servers required'),
        $args{start_tls}         ? (startTls             => $args{start_tls})         : (),
        baseDn             => $args{base_dn}             // _require('base_dn required'),
        bindDn             => $args{bind_dn}             // _require('bind_dn required'),
        bindPassword       => $args{bind_password}       // _require('bind_password required'),
        userBase           => $args{user_base}            // _require('user_base required'),
        userObjectClasses  => $args{user_object_classes}  // _require('user_object_classes required'),
        userFilters        => $args{user_filters}         // _require('user_filters required'),
        $args{timeout}          ? (timeout             => $args{timeout})            : (),
        $args{attributes}       ? (attributes           => $args{attributes})       : (),
        $args{provider_options} ? (providerOptions       => $args{provider_options}) : (),
        $args{root_ca}          ? (rootCa               => encode_base64($args{root_ca}, '')) : (),
    });
}

sub update_idp_f {
    my ($self, $idp_id, %args) = @_;
    $idp_id or _require('idp_id required');
    $self->_put_f("/idps/" . $self->_esc($idp_id), {
        name => $args{name} // _require('name required'),
        $args{display_name_mapping} ? (displayNameMapping => $args{display_name_mapping}) : (),
        $args{username_mapping}     ? (usernameMapping    => $args{username_mapping})     : (),
        $args{auto_register}        ? (autoRegister       => $args{auto_register})        : (),
    });
}

sub delete_idp_f {
    my ($self, $idp_id) = @_;
    $idp_id or _require('idp_id required');
    $self->_delete_f("/idps/" . $self->_esc($idp_id));
}

sub activate_idp_f {
    my ($self, $idp_id) = @_;
    $idp_id or _require('idp_id required');
    $self->_post_f("/idps/" . $self->_esc($idp_id) . "/_activate", {});
}

sub deactivate_idp_f {
    my ($self, $idp_id) = @_;
    $idp_id or _require('idp_id required');
    $self->_post_f("/idps/" . $self->_esc($idp_id) . "/_deactivate", {});
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Net::Async::Zitadel::Management - Async client for Zitadel Management API v1

=head1 VERSION

version 0.002

=head1 SYNOPSIS

    use IO::Async::Loop;
    use Net::Async::Zitadel;

    my $loop = IO::Async::Loop->new;
    my $z = Net::Async::Zitadel->new(
        issuer => 'https://zitadel.example.com',
        token  => $personal_access_token,
    );
    $loop->add($z);

    my $user = $z->management->create_human_user_f(
        user_name  => 'alice',
        first_name => 'Alice',
        last_name  => 'Smith',
        email      => 'alice@example.com',
    )->get;

=head1 DESCRIPTION

Async client for the Zitadel Management API v1. All methods have the C<_f>
suffix and return L<Future> objects. Mirrors the full API surface of
L<WWW::Zitadel::Management>.

Errors are thrown (or returned as failed Futures) as
L<Net::Async::Zitadel::Error> objects that stringify to their C<message>: an
answer that is not successful, or whose body is not JSON, is a
L<Net::Async::Zitadel::Error::API>, and a request that gets no answer
(refused, timeout, TLS) is a L<Net::Async::Zitadel::Error::Network>. What the
client sent in secret is replaced by C<[redacted]> in an error, and a
successful answer that is not JSON is described by status, content type and
length only.

No redirect is followed, also not by an C<http> client that is set up to follow
them: a C<3xx> answer is a L<Net::Async::Zitadel::Error::API> naming the origin
it points to.

Every value that is interpolated into the path - ids, metadata keys, domain
names, role keys, grant ids - is escaped. A value that is exactly C<.> or
C<..> cannot be a path segment and raises a
L<Net::Async::Zitadel::Error::Validation> before any request.

=head1 SEE ALSO

L<Net::Async::Zitadel>, L<WWW::Zitadel::Management>, L<Future>

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-net-async-zitadel/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
