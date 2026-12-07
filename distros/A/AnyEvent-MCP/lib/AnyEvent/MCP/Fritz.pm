package AnyEvent::MCP::Fritz;

use common::sense;
use Digest::MD5 ();
use Digest::SHA ();
use Encode ();
use MIME::Base64 ();
use URI ();
use XML::LibXML ();

use AnyEvent ();
use AnyEvent::HTTP ();
use AnyEvent::MCP ();

sub new {
   my ($class, %arg) = @_;

   bless \%arg, $class
}

sub bytes {
   Encode::encode ("UTF-8", $_[0], Encode::FB_CROAK () | Encode::LEAVE_SRC ())
}

sub xml {
   my ($body) = @_;

   my $doc = eval {
      XML::LibXML->load_xml (
         string => $body, no_network => 1, load_ext_dtd => 0, expand_entities => 0, recover => 0,
      )
   };
   $doc && !$doc->internalSubset or die "Invalid XML response\n";
   $doc
}

sub child {
   $_[0]->findvalue ("./*[local-name()='$_[1]']")
}

sub nodes {
   $_[0]->findnodes ("./*[local-name()='$_[1]']")
}

sub origin {
   my ($u) = @_;
   join ":", lc ($u->scheme), lc ($u->host), $u->port
}

# descriptor URLs and action paths never redirect credentials to another host
sub resolve_url {
   my ($base, $path) = @_;

   my $uri = URI->new_abs ($path, $base);
   $uri->scheme =~ /\Ahttps?\z/i && !$uri->userinfo && !defined $uri->fragment
      && origin ($uri) eq origin (URI->new ($base)) or die "URL outside configured origin\n";
   $uri->as_string
}

sub quote_digest {
   my ($value) = @_;

   $value !~ /[\x00-\x1f\x7f]/ or die "Invalid digest parameter\n";
   $value =~ s/([\\"])/\\$1/g;
   qq("$value")
}

sub digest_challenge {
   my ($header) = @_;

   $header =~ /\bDigest\s+(.+)/i or return;
   my $s = $1;
   my %p;
   while ($s =~ /\G\s*(?:,\s*)?([a-zA-Z0-9_-]+)\s*=\s*(?:"((?:\\.|[^"\\])*)"|([^,\s]+))/gc) {
      my ($key, $value) = (lc $1, defined $2 ? $2 : $3);
      $value =~ s/\\(.)/$1/g;
      $p{$key} = $value;
   }
   defined $p{realm} && length $p{nonce} or die "Invalid Digest challenge\n";
   \%p
}

sub digest_header {
   my ($p, $method, $uri, $user, $password, $body, $cnonce) = @_;

   my $algorithm = $p->{algorithm} || "MD5";
   my $hash = $algorithm =~ /\AMD5(?:-sess)?\z/i ? \&Digest::MD5::md5_hex
            : $algorithm =~ /\ASHA-256(?:-sess)?\z/i ? \&Digest::SHA::sha256_hex
            : die "Unsupported Digest algorithm\n";
   my %qop = map { lc $_ => 1 } split /\s*,\s*/, $p->{qop};
   my $qop = $qop{auth} ? "auth" : $qop{"auth-int"} ? "auth-int" : "";
   !length $p->{qop} || $qop or die "Unsupported Digest qop\n";

   $cnonce ||= unpack "H*", AnyEvent::MCP::random_bytes (16);
   my $nc = sprintf "%08x", ++$p->{nc};
   my $ha1 = $hash->(join ":", $user, $p->{realm}, $password);
   $ha1 = $hash->(join ":", $ha1, $p->{nonce}, $cnonce) if $algorithm =~ /-sess\z/i;
   my $ha2 = $hash->(join ":", $method, $uri, ($qop eq "auth-int" ? ($hash->($body)) : ()));
   my $response = $hash->(join ":", $ha1, $p->{nonce}, ($qop ? ($nc, $cnonce, $qop) : ()), $ha2);
   "Digest " . join ", ",
      "username=" . quote_digest ($user),
      "realm=" . quote_digest ($p->{realm}),
      "nonce=" . quote_digest ($p->{nonce}),
      "uri=" . quote_digest ($uri),
      "response=" . quote_digest ($response),
      "algorithm=$algorithm",
      (exists $p->{opaque} ? ("opaque=" . quote_digest ($p->{opaque})) : ()),
      ($qop ? ("qop=$qop", "nc=$nc", "cnonce=" . quote_digest ($cnonce))
            : $algorithm =~ /-sess\z/i ? ("cnonce=" . quote_digest ($cnonce)) : ())
}

# One cancellable HTTP exchange, including at most one authentication retry.
# Every callback is ($result, $error). The operation owns the HTTP guard.
sub request {
   my ($self, $op, $method, $url, $arg, $cb, $retried) = @_;

   my $limit = $arg->{limit} || 1024 * 1024;
   my $auth = $arg->{auth} ? $self->{auth} : "none";
   my $origin = origin (URI->new ($url));
   my $challenge = $self->{digest}{$origin};
   my %headers = %{$arg->{headers} || {}};
   $auth = "basic" if $auth eq "auto" && $self->{basic}{$origin};
   eval {
      if ($auth ne "none" && $auth ne "basic" && $challenge) {
         $headers{authorization} = digest_header ($challenge, $method, URI->new ($url)->path_query,
            (bytes $self->{user}), (bytes $self->{password}), $arg->{body});
      } elsif ($auth eq "basic") {
         $url =~ m{\Ahttps://}i or die "Basic authentication requires HTTPS\n";
         $headers{authorization} = "Basic " . MIME::Base64::encode_base64 (
            (bytes "$self->{user}:$self->{password}"), "");
      }
      1
   } or return $cb->(undef, "$@");

   my $body = "";
   $op->{http} = AnyEvent::HTTP::http_request $method, $url,
      headers => \%headers,
      (defined $arg->{body} ? (body => $arg->{body}) : ()),
      timeout => $arg->{timeout} || 15,
      proxy => undef, recurse => 0, persistent => 0,
      tls_ctx => $self->{verify_tls} ? "high" : "low",
      on_body => sub {
         return 0 if length ($body) + length ($_[0]) > $limit;
         $body .= $_[0];
         $arg->{on_progress}->(length $body) if $arg->{on_progress};
         1
      },
      sub {
         my ($data, $hdr) = @_;

         delete $op->{http};
         if ($hdr->{Status} == 401 && $auth ne "none" && $auth ne "basic" && !$retried) {
            my $next = eval { digest_challenge $hdr->{"www-authenticate"} };
            if ($next) {
               $self->{digest}{$origin} = $next;
               return $self->request ($op, $method, $url, $arg, $cb, 1);
            }
            if ($auth eq "auto" && $hdr->{"www-authenticate"} =~ /\bBasic\b/i && $url =~ m{\Ahttps://}i) {
               $self->{basic}{$origin} = 1;
               return $self->request ($op, $method, $url, $arg, $cb, 1);
            }
         }
         $cb->({ body => $body, headers => $hdr },
            !defined $data ? "HTTP $hdr->{Status}: $hdr->{Reason}"
            : $arg->{accept_status} || $hdr->{Status} >= 200 && $hdr->{Status} < 300 ? undef
            : "HTTP $hdr->{Status}");
      };
}

sub services {
   my ($self, $op, $cb) = @_;

   return $cb->($self->{services}, undef) if $self->{services};
   $self->request ($op, "GET", $self->{description}, { auth => 1 }, sub {
      my ($r, $err) = @_;
      return $cb->(undef, $err) if $err;
      my $list = eval {
         my $doc = xml $r->{body};
         my $base = $doc->findvalue ("/*/*[local-name()='URLBase']") || $self->{description};
         $base = resolve_url $self->{description}, $base;
         my @services;
         for my $n ($doc->findnodes ("//*[local-name()='serviceList']/*[local-name()='service']")) {
            my ($type, $id, $scpd, $control, $event) = map { child $n, $_ } qw(serviceType serviceId SCPDURL controlURL eventSubURL);
            $type =~ /\Aurn:[a-zA-Z0-9_.:-]+\z/ && length $id && length $scpd && length $control
               or die "Invalid service descriptor\n";
            push @services, {
               service_type => $type, service_id => $id,
               scpd_url => (resolve_url $base, $scpd), control_url => (resolve_url $base, $control),
               (length $event ? (event_url => (resolve_url $base, $event)) : ()),
            };
         }
         @services or die "No services in device description\n";
         \@services
      };
      return $cb->(undef, "$@") if $@;
      $cb->($self->{services} = $list, undef);
   });
}

sub find_service {
   my ($services, $name) = @_;

   my @matches = grep { $_->{control_url} eq $name || $_->{service_id} eq $name || $_->{service_type} eq $name } @$services;
   @matches == 1 or die @matches ? "Ambiguous service; use control_url\n" : "Unknown service\n";
   $matches[0]
}

sub actions {
   my ($self, $op, $service, $cb) = @_;

   return $cb->($self->{actions}{$service->{scpd_url}}, undef) if $self->{actions}{$service->{scpd_url}};
   $self->request ($op, "GET", $service->{scpd_url}, { auth => 1 }, sub {
      my ($r, $err) = @_;
      return $cb->(undef, $err) if $err;
      my $list = eval {
         my $doc = xml $r->{body};
         my %state;
         for my $v ($doc->findnodes ("//*[local-name()='serviceStateTable']/*[local-name()='stateVariable']")) {
            my %meta = (type => (child $v, "dataType"));
            my @allowed = map $_->textContent, $v->findnodes ("./*[local-name()='allowedValueList']/*[local-name()='allowedValue']");
            $meta{allowed_values} = \@allowed if @allowed;
            for my $field (qw(minimum maximum step)) {
               my @n = $v->findnodes ("./*[local-name()='allowedValueRange']/*[local-name()='$field']");
               $meta{$field} = $n[0]->textContent if @n;
            }
            my @default = nodes $v, "defaultValue";
            $meta{default} = $default[0]->textContent if @default;
            $state{child $v, "name"} = \%meta;
         }
         my @actions;
         for my $n ($doc->findnodes ("//*[local-name()='actionList']/*[local-name()='action']")) {
            my $name = child $n, "name";
            $name =~ /\A[A-Za-z_][A-Za-z0-9_.-]*\z/ or die "Invalid action name\n";
            my @arguments;
            for my $a ($n->findnodes ("./*[local-name()='argumentList']/*[local-name()='argument']")) {
               my ($name, $direction, $var) = map { child $a, $_ } qw(name direction relatedStateVariable);
               $name =~ /\A[A-Za-z_][A-Za-z0-9_.-]*\z/ && $direction =~ /\A(?:in|out)\z/
                  or die "Invalid argument descriptor\n";
               push @arguments, { %{$state{$var} || {}}, name => $name, direction => $direction, state_variable => $var };
            }
            push @actions, { name => $name, arguments => \@arguments };
         }
         \@actions
      };
      return $cb->(undef, "$@") if $@;
      $cb->($self->{actions}{$service->{scpd_url}} = $list, undef);
   });
}

sub soap {
   my ($service, $action, $arguments) = @_;

   ref $arguments eq "HASH" or die "Expected arguments object\n";
   my @input = grep $_->{direction} eq "in", @{$action->{arguments}};
   my %input = map { $_->{name} => 1 } @input;
   !grep !$input{$_}, keys %$arguments or die "Unknown SOAP argument\n";

   my $doc = XML::LibXML::Document->new ("1.0", "UTF-8");
   my $ns = "http://schemas.xmlsoap.org/soap/envelope/";
   my $envelope = $doc->createElementNS ($ns, "s:Envelope");
   $envelope->setAttributeNS ($ns, "s:encodingStyle", "http://schemas.xmlsoap.org/soap/encoding/");
   $doc->setDocumentElement ($envelope);
   my $body = $doc->createElementNS ($ns, "s:Body");
   $envelope->appendChild ($body);
   my $call = $doc->createElementNS ($service->{service_type}, "u:$action->{name}");
   $body->appendChild ($call);
   for my $arg (@input) {
      my $name = $arg->{name};
      # Some FRITZ extensions mark arguments optional in the PDF, not SCPD.
      next unless exists $arguments->{$name};
      my $v = $arguments->{$name};
      defined $v && !ref $v or die "SOAP argument $name must be a scalar string or number\n";
      my $element = $doc->createElement ($name);
      $element->appendText ("$v");
      $call->appendChild ($element);
   }
   $doc->toString
}

sub invoke {
   my ($self, $op, $service, $action, $arguments, $cb) = @_;

   my $body = eval { soap $service, $action, $arguments };
   return $cb->(undef, "$@") if $@;
   $self->request ($op, "POST", $service->{control_url}, {
      auth => 1, body => $body, headers => {
         "content-type" => 'text/xml; charset="utf-8"',
         soapaction => qq("$service->{service_type}#$action->{name}"),
      },
   }, sub {
      my ($r, $err) = @_;
      my $doc = eval { xml $r->{body} };
      if ($doc) {
         my ($fault) = $doc->findnodes ("//*[local-name()='Body']/*[local-name()='Fault']");
         if ($fault) {
            my $code = $fault->findvalue (".//*[local-name()='errorCode']");
            my $desc = $fault->findvalue (".//*[local-name()='errorDescription']") || child ($fault, "faultstring");
            return $cb->(undef, "SOAP fault $code: $desc");
         }
      }
      return $cb->(undef, $err) if $err;
      return $cb->(undef, "Invalid SOAP response") unless $doc;
      my ($response) = grep $_->localname eq "$action->{name}Response" && $_->namespaceURI eq $service->{service_type},
         $doc->findnodes ("//*[local-name()='Body']/*");
      $response or return $cb->(undef, "Unexpected SOAP response");
      $cb->({ map { $_->localname => $_->textContent } grep $_->nodeType == 1, $response->childNodes }, undef);
   });
}

sub pbkdf2 {
   my ($password, $salt, $iterations) = @_;

   $iterations =~ /\A[0-9]+\z/ && $iterations >= 1 && $iterations <= 1000000
      or die "Invalid PBKDF2 iteration count\n";
   my $u = Digest::SHA::hmac_sha256 ($salt . pack ("N", 1), $password);
   my $out = $u;
   for (2..$iterations) {
      $u = Digest::SHA::hmac_sha256 ($u, $password);
      $out ^= $u;
   }
   $out
}

sub sid_response {
   my ($challenge, $password) = @_;

   if ($challenge =~ /^2\$/) {
      my (undef, $i1, $s1, $i2, $s2) = split /\$/, $challenge;
      $s1 =~ /\A(?:[0-9a-f]{2}){1,128}\z/i && $s2 =~ /\A(?:[0-9a-f]{2}){1,128}\z/i
         or die "Invalid SID challenge\n";
      my $h1 = pbkdf2 ((bytes $password), (pack "H*", $s1), $i1);
      return "$s2\$" . unpack ("H*", pbkdf2 ($h1, (pack "H*", $s2), $i2));
   }
   $challenge =~ /\A[0-9a-zA-Z]{1,128}\z/ or die "Invalid SID challenge\n";
   my $s = "$challenge-$password";
   $s =~ s/[^\x00-\xff]/./g;
   "$challenge-" . Digest::MD5::md5_hex (Encode::encode ("UTF-16LE", $s))
}

sub form_data {
   my ($arg) = @_;

   my $uri = URI->new ("http://localhost/");
   $uri->query_form (map { $_ => $arg->{$_} } sort keys %$arg);
   $uri->query
}

sub valid_sid {
   $_[0] =~ /\A[0-9a-f]{16}\z/i && $_[0] ne "0000000000000000"
}

sub sid {
   my ($self, $op, $cb) = @_;

   my $url = "$self->{web}/login_sid.lua";
   my $query = "?version=2" . ($self->{sid} ? "&sid=$self->{sid}" : "");
   $self->request ($op, "GET", $url . $query, {}, sub {
      my ($r, $err) = @_;
      return $cb->(undef, $err) if $err;
      my $doc = eval { xml $r->{body} };
      return $cb->(undef, "Invalid SID response") unless $doc;
      my $root = $doc->documentElement;
      my $sid = child $root, "SID";
      return $cb->($self->{sid} = $sid, undef) if valid_sid $sid;
      delete $self->{sid};
      my $block = child $root, "BlockTime";
      # No further login attempt during the router's lockout period.
      return $cb->(undef, "FRITZ login blocked for $block seconds") if $block =~ /\A[0-9]+\z/ && $block > 0;
      my $response = eval { sid_response ((child $root, "Challenge"), $self->{password}) };
      return $cb->(undef, "$@") if $@;
      $self->request ($op, "POST", "$url?version=2", {
         body => (form_data { username => $self->{user}, response => $response }),
         headers => { "content-type" => "application/x-www-form-urlencoded" },
      }, sub {
         my ($r, $err) = @_;
         return $cb->(undef, $err) if $err;
         my $doc = eval { xml $r->{body} };
         return $cb->(undef, "Invalid SID response") unless $doc;
         my $sid = child $doc->documentElement, "SID";
         valid_sid $sid or return $cb->(undef, "FRITZ login failed");
         $cb->($self->{sid} = $sid, undef);
      });
   });
}

sub call_record {
   my ($line) = @_;

   $line =~ s/[\r\n]+\z//;
   my ($time, $kind, $id, @arg) = split /;/, $line, -1;
   my %fields = (
      RING       => [qw(caller called line)],
      CALL       => [qw(extension caller called line)],
      CONNECT    => [qw(extension remote)],
      DISCONNECT => [qw(duration)],
   );
   my $fields = $fields{$kind} or return;
   pop @arg if @arg && $arg[-1] eq "" && @arg > @$fields;
   @arg == @$fields && $id =~ /\A[0-9]+\z/ or return;
   my %data = (time => $time, kind => lc $kind, connection_id => $id, map { $fields->[$_] => $arg[$_] } 0..$#$fields);
   \%data
}

1;
