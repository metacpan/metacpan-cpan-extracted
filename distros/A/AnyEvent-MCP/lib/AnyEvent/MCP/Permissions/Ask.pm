=head1 NAME

AnyEvent::MCP::Permissions::Ask - pluggable external permission prompts

=head1 DESCRIPTION

Invokes an external permission helper asynchronously and receives its
semantic answer. Inherits the subprocess transport from
L<AnyEvent::MCP::Helper> and adds permission-specific result decoding,
form projection and native MCP integration.

For the language-independent helper protocol, configuration, tutorial
and integration examples, see L<AnyEvent::MCP::Permissions::Helper>.
For preparing offers, validating answers and saving rules, see
L<AnyEvent::MCP::Server::Permissions>.

=head1 METHODS

=over

=item $ask = AnyEvent::MCP::Permissions::Ask->new (%config)

Options C<helper> (executable or argv array), C<timeout> (seconds, default
300), and C<max_size> (output bytes, default 1 MiB) are inherited from
L<AnyEvent::MCP::Helper>.

=item $ask->ask ($offer, $done->($success, $decision))

Send the public semantic offer and receive an answer or error. Success
means an answer was obtained, not that permission was granted.

=item $ask->cancel ($reason)

Cancel the helper and reap its child asynchronously.

=item $job = AnyEvent::MCP::Permissions::Ask->elicitation ($req, %config)

Handle a permission-aware modern MCP input request. The client must
advertise the permission extension described in
L<AnyEvent::MCP::Permissions::Helper/Native MCP integration>.
Invokes the helper once, converts its semantic answer into a flat MCP
form response, and replies to C<$req>. Propagates cancellation to the
helper. C<%config> contains constructor options for the helper runner.

Returns the helper job. A request without a permission offer is an error;
route ordinary form requests to a separate renderer.

=back

=head1 FORM UTILITIES

The following package functions work with public semantic offers, not
the private prepared requests returned by the permission engine. They
project an offer into ordinary form elicitation or translate a form
answer back into a semantic answer. They do not construct rules or
authorize operations.

The stage is C<choice>, C<rule>, or C<complete>. C<choice> is the initial
decision form, C<rule> selects persistent settings, and C<complete>
offers all selections in a single form. In the rule stage C<$previous>
is the semantic answer from the initial choice stage.

=over

=item @names = AnyEvent::MCP::Permissions::Ask::dimension_names ($offer)

Return the offered dimension names in display order.

=item $schema = AnyEvent::MCP::Permissions::Ask::schema ($offer, $stage, $previous)

Return the JSON schema for the specified stage. The default stage is
C<choice>.

=item $message = AnyEvent::MCP::Permissions::Ask::message ($offer, $stage)

Format the operation, context and bounded detail previews as a
human-readable prompt. The optional C<rule> stage also describes the
available grant and scope choices.

=item $params = AnyEvent::MCP::Permissions::Ask::form ($offer, $stage, $previous)

Return the complete C<elicitation/create> form parameters (mode, message
and requestedSchema) for the given stage.

=item $answer = AnyEvent::MCP::Permissions::Ask::decision ($offer, $response, $stage, $previous)

Decode an ordinary MCP form response into a semantic answer.
Decline or cancel produces deny-once. In the choice stage an
C<allow-always> or C<deny-always> result still needs rule settings.
In the rule stage C<back> is an intermediate answer, not a valid
final permission decision. Invalid response shape throws an exception.
The engine still needs to validate the actual final selections.

=item $response = AnyEvent::MCP::Permissions::Ask::response ($offer, $answer)

Flatten a final semantic answer into a complete form response.
Custom regex scopes cannot be represented here. Dies on an invalid
answer or form shape. This is not authorization validation.

=item $offer = AnyEvent::MCP::Permissions::Ask::permission_offer ($req)

Extract the semantic permission offer from an embedded input request's
outer result metadata, or return undef if there is no such offer.
Malformed permission metadata can throw an exception. Call this
before selecting a permission helper instead of an ordinary form
renderer.

=item $text = AnyEvent::MCP::Permissions::Ask::detail_text ($label, $text)

Format a display-only detail. Escape control characters, show character
and byte counts, and limit the preview to 65536 characters, marking
incomplete previews.

=back

=head1 SEE ALSO

L<AnyEvent::MCP::Permissions::Helper>, L<AnyEvent::MCP::Helper>,
L<AnyEvent::MCP::Server::Permissions>.


=cut

package AnyEvent::MCP::Permissions::Ask;

use common::sense;
use AnyEvent::MCP ();
use AnyEvent ();
use parent "AnyEvent::MCP::Helper";

sub dimension_names {
   my ($request) = @_;
   my %remaining = map { $_ => 1 } keys %{$request->{dimensions} || {}};
   my @first = @{$request->{dimension_order} || []};
   delete @remaining{@first};
   (@first, sort keys %remaining)
}

our $extension = "de.schmorp.anyevent-mcp/permission";

sub valid_duration {
   my ($s, $max) = @_;
   defined $s && !ref $s && $s =~ /\A[1-9][0-9]*\z/
      && $max > 0 && length $s <= length $max && $s <= $max
}

sub duration_label {
   my ($seconds) = @_;
   for my $unit ([604800, "week"], [86400, "day"], [3600, "hour"], [60, "minute"], [1, "second"]) {
      unless ($seconds % $unit->[0]) {
         my $n = $seconds / $unit->[0];
         return "$n $unit->[1]" . ($n == 1 ? "" : "s");
      }
   }
}

sub schema {
   my ($request, $stage, $previous) = @_;

   $stage ||= "choice";
   my $rule = $stage eq "rule";
   my $complete = $stage eq "complete";
   my $persistent = grep $_ eq "allow-always", @{$request->{decisions}};
   my $chosen = $previous->{decision};
   my $allow = !$rule || $chosen eq "allow-always";
   my $deny = !$rule || $chosen eq "deny-always";

   my $properties = {
      decision => {
         type    => "string",
         enum    => $rule ? ["back", $chosen] : $request->{decisions},
         default => $rule ? $chosen : "deny-once",
         title   => $rule ? "Save rule or go back" : "Decision",
      },
   };

   $properties->{message} = {
      type      => "string",
      title     => "Reason if denied (optional)",
      maxLength => 2048,
      default   => $previous->{message} // "",
   } unless $rule;

   if ($allow && @{$request->{sandbox_grant_choices}}) {
      $properties->{sandbox_grants} = {
         type    => "array",
         title   => "Allowed sandbox grants",
         items   => { anyOf => [map {
            my $description = $request->{sandbox_grant_descriptions}{$_};
            +{ const => $_, title => $_ . (length $description ? " - $description" : "") }
         } @{$request->{sandbox_grant_choices}}] },
         default => $request->{sandbox_grants},
      };
   }

   if ($persistent && ($rule || $complete)) {
      $properties->{lifetime} = {
         type    => "string",
         oneOf   => [map { +{ const => $_->{value}, title => $_->{label} } } @{$request->{lifetimes}}],
         default => $request->{lifetime_default},
         title   => "Rule lifetime",
      };
      if ($request->{lifetime_max}) {
         push @{$properties->{lifetime}{oneOf}}, {const => "custom", title => "Custom duration"};
         $properties->{lifetime_seconds} = {
            type => "integer",
            title => "Custom duration in seconds (only with Custom duration)",
            minimum => 1,
            maximum => 0 + $request->{lifetime_max},
         };
      }

      my @paths = grep defined && !ref, @{$request->{paths} || []};
      $properties->{path} = {
         type    => "string",
         title   => "Deny-always file scope (empty means all paths)",
         oneOf   => [{ const => "", title => "All paths" }, map { +{ const => $_, title => $_ } } @paths],
         default => $paths[0],
      } if $deny && @paths;

      for my $name (dimension_names $request) {
         my $dim = $request->{dimensions}{$name};
         next if !$complete && @{$dim->{choices}} == 1;
         $properties->{"dim_$name"} = {
            type    => "string",
            title   => "$dim->{label} scope",
            oneOf   => [map { +{ const => $_->{id}, title => $_->{label} } } @{$dim->{choices}}],
            default => $dim->{default},
         };
      }
   }

   { type => "object", required => ["decision"], properties => $properties }
}

sub message {
   my ($request, $stage) = @_;

   my $json = AnyEvent::MCP::json;
   my %label = (
      name                   => "Server",
      program                => "Program",
      selected_workdir       => "Selected workdir",
      multibroker_alias      => "Multibroker alias",
      tool                   => "Tool",
      action                 => "Action",
      action_description     => "Action description",
      sandbox_implementation => "Sandbox",
      paths                  => "Paths",
   );

   my $reason = $request->{reason};
   $reason =~ s/([\x00-\x08\x0b-\x1f\x7f-\x9f\x{202a}-\x{202e}\x{2066}-\x{2069}])/sprintf "\\u{%X}", ord $1/ge
      if defined $reason;

   join "\n",
      "Permission request",
      ($request->{critical} ? "CRITICAL REQUEST: review the authority carefully before approving." : ()),
      "Requested sandbox grants: " . join (", ", @{$request->{sandbox_grants}}),
      (map { "$label{$_}: " . $json->encode ($request->{$_}) }
         grep defined $request->{$_},
            qw(name program multibroker_alias tool action action_description sandbox_implementation selected_workdir paths)),
      (defined $reason ? "Reason: $reason" : ()),
      (map {
         my $dim = $request->{dimensions}{$_};
         "$dim->{label}: " . $json->encode ($dim->{value})
      } dimension_names ($request)),
      (map { detail_text ($_, $request->{details}{$_}) } sort keys %{$request->{details} || {}}),
      ($stage && $stage eq "rule" ? (
         "Available sandbox grants:",
         (map {
            my $description = $request->{sandbox_grant_descriptions}{$_};
            "  $_" . (defined $description && length $description ? " - $description" : "")
         } @{$request->{sandbox_grant_choices}}),
         (map {
            my $dim = $request->{dimensions}{$_};
            map { "  " . $json->encode ($_->{label}) }
               @{$dim->{choices}}
         } dimension_names ($request))
      ) : ())
}

sub form {
   my ($offer, $stage, $previous) = @_;

   {
      mode => "form",
      message => $stage eq "rule" ? "Configure the persistent permission rule.\n"
         . ($previous->{decision} eq "deny-always" ? "Denial reason: " . ($previous->{message} // "(none)") . "\n" : "")
         . message ($offer, $stage) : message ($offer),
      requestedSchema => schema ($offer, $stage, $previous),
   }
}

sub detail_text {
   my ($label, $text) = @_;

   defined $text && !ref $text
      or die "Invalid permission detail\n";

   my $chars = length $text;
   my $bytes = length AnyEvent::MCP::utf8enc $text;
   my $truncated = $chars > 65536;
   $text = substr $text, 0, 65536;
   $text =~ s/([\x00-\x08\x0b-\x1f\x7f-\x9f\x{202a}-\x{202e}\x{2066}-\x{2069}])/sprintf "\\u{%X}", ord $1/ge;
   $label =~ s/([\x00-\x1f\x7f-\x9f\x{202a}-\x{202e}\x{2066}-\x{2069}])/sprintf "\\u{%X}", ord $1/ge;

   "$label: $chars characters, $bytes UTF-8 bytes\n\n"
      . ($truncated ? "WARNING: INCOMPLETE PREVIEW. Additional text is not shown here.\n\n" : "")
      . $text
}

sub decision {
   my ($offer, $response, $stage, $previous) = @_;

   $stage ||= "choice";
   ref $response eq "HASH" && defined $response->{action} && !ref $response->{action}
      or die "Invalid elicitation response\n";
   return { decision => "deny-once" } if $response->{action} eq "decline" || $response->{action} eq "cancel";
   $response->{action} eq "accept" && ref $response->{content} eq "HASH"
      or die "Invalid elicitation action\n";

   my $content = $response->{content};
   my $properties = schema ($offer, $stage, $previous)->{properties};
   !grep !exists $properties->{$_}, keys %$content
      or die "Unknown permission form field\n";
   my $choice = $content->{decision};
   defined $choice && !ref $choice && (grep $_ eq $choice, @{$properties->{decision}{enum}})
      or die "Invalid permission decision\n";
   return { decision => "back" } if $choice eq "back";

   my $answer = { decision => $choice };
   my $allow = $choice =~ /\Aallow-/;
   my $message = $stage eq "rule" ? $previous->{message} : $content->{message};
   if (!$allow && defined $message) {
      !ref $message && length $message <= 2048 && $message !~ /[\r\n]/
         or die "Invalid permission message\n";
      # \S on older perls depends on the string's UTF-8 flag (e.g. U+00A0).
      $answer->{message} = $message if $message =~ /\P{White_Space}/;
   }

   return $answer if $stage eq "choice" && $choice =~ /-always\z/;

   $answer->{sandbox_grants} = $content->{sandbox_grants} if $allow && exists $content->{sandbox_grants};
   if ($choice =~ /-always\z/) {
      die "Select Custom duration when supplying custom duration seconds\n"
         if exists $content->{lifetime_seconds} && $content->{lifetime} ne "custom";

      if (exists $content->{lifetime}) {
         my $lifetime = $content->{lifetime};
         if (defined $lifetime && !ref $lifetime && $lifetime eq "custom") {
            valid_duration ($content->{lifetime_seconds}, $offer->{lifetime_max})
               or die "Invalid custom permission rule duration\n";
            $lifetime = "$content->{lifetime_seconds}";
         }
         $answer->{lifetime} = $lifetime;
      }
      $answer->{scopes} = { map { substr ($_, 4) => $content->{$_} } grep /\Adim_/, keys %$content };
      if (!$allow && exists $content->{path}) {
         defined $content->{path} && !ref $content->{path}
            or die "Invalid denial path\n";
         $answer->{path} = length $content->{path} ? $content->{path} : undef;
      }
   }

   $answer
}

sub response {
   my ($offer, $answer) = @_;

   ref $answer eq "HASH" && !grep !/\A(?:decision|message|sandbox_grants|scopes|path|lifetime)\z/, keys %$answer
      or die "Invalid permission helper answer\n";

   my %content = %$answer;
   if (exists $content{scopes}) {
      my $scopes = delete $content{scopes};
      ref $scopes eq "HASH" && !grep { !defined || ref } values %$scopes
         or die "Native permission scopes must select offered IDs\n";
      @content{map "dim_$_", keys %$scopes} = values %$scopes;
   }
   if (exists $content{path} && !defined $content{path}) {
      $content{path} = "";
   }
   delete $content{sandbox_grants} if !@{$offer->{sandbox_grant_choices}}
      && ref $content{sandbox_grants} eq "ARRAY" && !@{$content{sandbox_grants}};

   if (exists $content{lifetime}
       && !grep $_->{value} eq $content{lifetime}, @{$offer->{lifetimes}}) {
      valid_duration ($content{lifetime}, $offer->{lifetime_max})
         or die "Invalid custom permission rule duration\n";
      $content{lifetime_seconds} = 0 + $content{lifetime};
      $content{lifetime} = "custom";
   }
   my $response = { action => "accept", content => \%content };
   decision ($offer, $response, "complete"); # check form shape, not authority
   $response
}

sub permission_offer {
   my ($req) = @_;

   my $meta = $req->{input_result_meta}{$extension};
   return unless defined $meta;
   ref $meta eq "HASH" or die "Invalid permission metadata\n";
   my $offer = $meta->{$req->{id}};
   return unless defined $offer;
   $req->{method} eq "elicitation/create" && ref $offer eq "HASH" && $offer->{version} == 1
      or die "Invalid permission offer\n";
   $offer
}

sub elicitation {
   my ($class, $req, %kv) = @_;

   my $offer = permission_offer $req or die "Not a permission elicitation\n";
   my $job = $class->new (%kv);
   my $old_cancel = $req->{on_cancel};
   $req->{on_cancel} = sub { $job->cancel; $old_cancel->(@_) if $old_cancel };
   $job->ask ($offer, sub {
      my ($success, $answer) = @_;

      return if $req->{finished};
      return $req->error (-32603, $answer) unless $success;
      my $response = eval { response ($offer, $answer) };
      return $req->error (-32603, "Invalid permission helper decision: $@") if $@;
      $req->reply ($response);
   });
   $job
}

sub _decode {
   my ($self, $status, $output) = @_;

   return (1, { decision => "allow-once" }) if !length $output && !$status;
   return (1, { decision => "deny-once" }) if !length $output && $status == 1 << 8;
   my ($success, $answer) = $self->SUPER::_decode ($status, $output);
   return (0, "Permission helper answer must be an object") if $success && ref $answer ne "HASH";
   ($success, $answer)
}

sub ask {
   my ($self, $prepared, $done) = @_;

   local $self->{helper} = $self->{helper}
      || $ENV{PERL_ANYEVENT_MCP_PERMISSION_HELPER} || "anyevent-mcp-askpermission";
   $self->SUPER::ask ($prepared, $done);
}

1
