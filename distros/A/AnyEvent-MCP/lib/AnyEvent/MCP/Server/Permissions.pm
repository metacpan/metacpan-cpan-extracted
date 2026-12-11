=head1 NAME

AnyEvent::MCP::Server::Permissions - action authorization and sandbox grants

=head1 SYNOPSIS

   my $permissions = AnyEvent::MCP::Server::Permissions->new (
      name           => "example",
      actions        => { read => "Read file contents", write => "Modify files" },
      sandbox_grants => {
         "workdir-read"  => [],
         "workdir-write" => ["workdir-read"],
      },
      sandbox_grant_descriptions => {
         "workdir-read" => "Read the configured workdir",
      },
      sandbox_implementation => "bubblewrap",
   );

   my $grant = $req->require_permission ({
      tool           => $req->{tool},
      action         => "read",
      dimensions     => { subject => {
         label => "File", value => $path,
         choices => [{ label => "this file", match => $path }],
      } },
      sandbox_grants => ["workdir-read"],
      reason         => "read $path",
   });

=head1 DESCRIPTION

This module lets an MCP server check whether a tool operation is allowed
before doing the work. It applies ordered permission rules and asks the
user when a decision is needed. Users can allow or deny one operation,
or save a rule for future requests.

Attach a Permissions object to your server, then have each tool call
C<< $req->require_permission >> before starting its operation. The tool
describes what it wants to do and which worker privileges it needs. An
allowed request receives the granted sandbox privileges; a denied request
must not proceed.

By default, questions go to a local graphical or terminal helper. You can
instead configure the server to ask through an MCP client that supports
form elicitation. Saved rules can answer later requests without another
prompt; see L</RULE FILES>.

For HTTP, the transport must authenticate callers before dispatching MCP
requests. This module then authorizes operations for the accepted caller. The tool
must enforce the returned grants, for example by constructing a restricted
sandbox. The permission engine does not construct that sandbox or enforce
worker isolation itself.

=head2 The three separate questions

=over

=item Authentication

Establishes who may call the MCP endpoint.

=item Authorization

The permission engine decides whether a requested B<action> on a B<subject>
may proceed and which B<sandbox grants> the user approved.

=item Enforcement

The application's sandbox or other enforcement determines what the operation
can actually do.

=back

None of the three substitutes for the others.

For example, a user may approve C<write> on a project but only with
C<workdir-write> authority. This does not authorize an arbitrary
command with network access, and an approval to write a buffer does not
imply approval to save it. Ask before side effects: permission prompts
can restart the tool callback. See
L<AnyEvent::MCP::Server::Toolset/Permission checks and retries>
and L<AnyEvent::MCP::Intro> for examples from actual servers.

=head1 PERMISSION REQUESTS

A request names an C<action> (a server-defined class of authority such as
C<inspect>, C<read>, C<write>, C<manage> or C<exec>), optional named
C<dimensions>, and the C<sandbox_grants> required by its worker. These are independent:
authorization to write does not imply authorization to read, although
sandbox-level C<workdir-write> may imply C<workdir-read>. C<tool> in the
request is optional human-readable context; rules match the separately
supplied dispatched tool name, not this label.

An action may have a short human-readable description declared in C<actions>.
C<sandbox_grant_descriptions> similarly describes worker privileges, and
C<sandbox_implementation> identifies the enforcement environment (for example,
C<bubblewrap> or C<NONE - UNSANDBOXED>). These labels are explanatory, not
authorization identifiers, and the trusted server supplies them.
Optional C<context> contains application-specific JSON data for helpers,
independent of rule matching. For example, mcp-fs exec includes the actual
argv, stdin byte count and input encoding.

C<details> optionally maps plain display labels to Unicode text, for example
C<< { "View patch" => $diff } >>. These details are display-only and never
participate in rule matching or persistence. Supply complete text; the UI
chooses presentation, escaping and preview limits. Labels carry no UI
punctuation such as an ellipsis. The local graphical helper opens a text viewer;
terminal and native MCP forms include bounded previews in the prompt.

=head1 RULE FILES

Rules are evaluated in order, with the first match deciding. For example:

   [rule]
   decision=allow
   action=read
   match.subject=^/home/example/documents/
   sandbox-grants=workdir-read

   [rule]
   decision=deny
   action=^

An invalid saved rule (including an obsolete pre-1.0 field) is an error.
The server checks the rules at construction and when reading them for
permission checks. Repair the file explicitly; invalid rules are never
silently ignored or discarded by saving a new permission. Automatic rules
still take precedence. Explicit saves do not validate the supplied rule
semantics; reading an existing malformed policy and file I/O errors fail.
The standalone rule editor can inspect rules without the application's grant registry.

An optional C<[preferences]> section stores the last selected scope kind
as C<choice.NAME> and the last selected C<lifetime>. These values only
preselect choices in new rule editors; they never participate in rule
matching. They survive deletion and expiry of rules.
Set C<readonly=1> in this section to keep using the stored defaults
without updating them when saving new rules. Omit it or set C<readonly=0>
to remember new selections again.

=over

=item C<decision>

C<allow>, C<deny> or C<ask>. Required; omitted decisions are invalid.
An explicit ask rule takes precedence over later allow rules.

=item C<action>

Server-defined action class, not the allow/deny/ask decision. As with
C<match.NAME>, a leading C<^> selects a regular expression; otherwise
the name matches exactly.

=item C<tool>

Optional restriction on the actual dispatched tool name. Uses the same
exact-or-regex convention as C<action>. Does not match if the caller
has not supplied a dispatched tool name. This is distinct from any
application-defined C<match.tool> dimension.

=item C<match.NAME>

Restriction on a named dimension. A matcher beginning with C<^> is a Perl
regular expression; otherwise it matches exactly. An omitted matcher
does not restrict that dimension.

=item C<sandbox-grants>

An allow rule requires C<sandbox-grants>, which may be empty for actions
that need no worker grants. It matches only requests whose required grants
(including implied grants) are contained in the allowed closure. Omitted
C<sandbox-grants> on deny and ask rules matches any requested grants.

=item C<path>, C<message>

Deny rules may also specify an exact C<path> matched against any entry in
the request's C<paths> array and a human-readable C<message> included in
subsequent denial errors.
Neither field is permitted on allow rules. Exact-path denials apply even
when an operation requires additional sandbox grants for other files.
File paths are lexical strings, not a sandbox or inode identity.

=item C<expires>

An optional C<expires> field is an unsigned integer Unix timestamp. Rules
with C<expires> at or before the current time are removed from the returned
list on every read, before matching. Omit it for indefinite rules. Reads do
not rewrite the file; the next ordinary save removes expired entries from
disk. Permission prompts offer indefinite, 15 minutes, 1 hour or 16 hours.
Expiry does not interrupt operations already authorized.

=back

With no matching rule the user is asked.

Decisions received after asynchronous prompting are rechecked against the
current policy. Persistent answers are appended. Rule files are private,
updates use locking and atomic rename, and failed persistence is reported as
a failed grant rather than a successful permanent authorization.

=head1 METHODS

=over

=item $permissions = AnyEvent::MCP::Server::Permissions->new (%config)

Creates a permission engine. It does not enforce worker isolation.
Options are:

=over

=item actions => { $action => $description, ... }

Maps action names to descriptions, defaulting to an empty hash. When
nonempty, unknown actions are rejected.

=item sandbox_grants => { $grant => [$implied_grant...], ... }

Defines grant names and their implications, defaulting to an empty hash.
Every requested or implied grant must be declared.

=item sandbox_grant_descriptions => { $grant => $description, ... }

=item sandbox_grant_descriptions => $callback->($request)

Optional display descriptions. The callback returns a description hash
reference. These labels come from the server; request-supplied overrides
are ignored.

=item sandbox_grant_severities => { $grant => $severity, ... }

Optional presentation hints for declared grants: C<normal> (the default),
C<warning> or C<danger>. Helpers may use these to emphasize individual
capabilities. They describe the server's assessment of the authority,
not the authorization policy. Request-supplied overrides are ignored.
They do not change grant implications, rule matching or critical requests.

=item sandbox_implementation => $description

=item sandbox_implementation => $callback->($request)

Optional display label, such as C<bubblewrap>, or a callback returning it. It does not select or
construct an enforcement mechanism.

=item rules => [$rule...]

Ordered in-memory rule hashes, defaulting to an empty array.
See L</RULE FILES> for their fields.

=item file => $file

UTF-8 rule file. When supplied, rules are read from this file on permission
checks. A missing file supplies an empty rule list.

=item name => $name

Optional name used for display and, when C<file> is omitted, the default
filename C<$XDG_CONFIG_HOME/anyevent-mcp/rules/NAME.ini>, or
C<$HOME/.config/anyevent-mcp/rules/NAME.ini>. Without a name or file,
policy stays in memory. Applications can supply a different C<file>;
C<mcp-fs> uses C<anyevent-mcp/rules/fs-NAME.ini>.

=item program => $name

Optional application name for helper display and application-specific decisions,
independent of the permission profile name. It does not affect rule matching.

=item ask => $method

C<helper>, C<tty>, C<tk>, C<ansi>, C<xterm-ansi>, C<auto>, C<mcp> or C<none>. When omitted, uses
C<PERL_ANYEVENT_MCP_PERMISSION_ASK>, defaulting to C<helper>.
C<none> denies only otherwise-unresolved checks without prompting.
C<helper> prompts locally using the configured helper, or the bundled
helper with automatic local interface selection. C<tty>, C<tk>,
C<ansi> and C<xterm-ansi> run the built-in permission helper with only
that interface, ignoring custom helper settings and without interface
fallback. C<auto> uses modern MCP form elicitation when advertised for
the request, otherwise the helper. C<mcp> requires modern
form elicitation and fails when unavailable. A declined prompt never
falls back to a different approval mechanism.

Client-side elicitation delegates permission authority to the client.
Form capability advertisement is not evidence of human approval.
Choosing C<mcp> also trusts that MCP client to assert the original user
whose saved permission rules are evaluated, even for calls whose rules
already allow or deny without asking. C<auto> grants that identity trust
only where its modern elicitation path was selected. C<helper>, C<tty>,
C<tk>, C<ansi> and C<xterm-ansi> do not trust client-supplied
user assertions. Use C<mcp> and C<auto> only with clients trusted to
make permission decisions.

=item ask => $callback->($prepared, $done->($success, $decision))

Local asynchronous asking callback. C<$prepared> is the public semantic offer
(see L<AnyEvent::MCP::Permissions::Helper>); C<$done> receives a semantic decision
hash on success or an error on failure.
Callback success means a decision was obtained, not that access was granted.

=item helper => $executable

=item helper => [$executable, $arg...]

External helper, not a shell command. Defaults to
C<PERL_ANYEVENT_MCP_PERMISSION_HELPER> or C<anyevent-mcp-askpermission>.

=item timeout => $seconds

External helper timeout, defaulting to 300 seconds. Also determines the
lifetime of each modern permission continuation. Use a positive value;
zero makes continuations expire immediately, while the helper treats
zero as its default timeout.

=item auto_axis => $axis

Default selector for bare names in automatic rules: C<action> (the default),
C<tool> or C<grants>. For example, mcp-fs uses C<grants> and mcp-multibroker
uses C<tool>.

=item auto_rules => $rules

Ordered process-local permission rules, each C<[DECISION, SPEC]> where
C<DECISION> is C<allow> or C<deny>. See L</auto_rules> for the specification
syntax. These rules are compiled to ordinary permission rules, evaluated
before saved rules and prompting, and never saved in the rule file.

=back

=item $grant = $permissions->check ($request, $tool)

C<$request> contains C<action>, C<reason>, and C<sandbox_grants> (an array
reference; it may be empty). C<tool> in the request is optional display
context. The separate optional C<$tool> argument is the trusted dispatched
MCP tool name for rule matching; the server supplies it from the call.
C<dimensions> is an optional hash of independent, named identities. Every
dimension has a display C<label>, a nonempty C<value>, and an array of
permitted persistent C<choices>, each with C<label>, C<match> and an
optional stable C<id>. For example:

   dimensions => {
      origin => {
         label => "Origin",
         value => "https://example.org:8443",
         default => "https://example.org:8443",
         choices => [
            { id => "exact", label => "This origin", match => "https://example.org:8443" },
            { id => "any", label => "Any origin", match => "^" },
         ],
      },
   }

C<default> optionally selects the initially proposed matcher for persistent
rule prompts; it must be one of the offered choices. Without it, the first
choice is selected.
The engine does not interpret dimension names. Saved rules use
C<match.origin>, C<match.subject>, C<match.workdir>, or any other
C<match.NAME>. Every selected matcher must match the corresponding request
value. A saved matcher for a missing dimension does not match. An omitted
C<match.NAME> in a manually written rule matches any value, including absent
dimensions; persistent prompts instead require a choice for every dimension.
An empty choices array disables permanent approvals, not one-time approvals.
An optional C<dimension_order> array lists dimension names in the preferred
display order; unlisted dimensions follow alphabetically. This affects only
the prompts, not rule matching or stored matcher names.
C<critical> marks an individual request as requiring deliberate confirmation
when prompted. Set it sparingly in server code, not from tool arguments.
It is a presentation hint, not a rule dimension, and does not override
automatic or saved decisions.
Matchers are literal unless beginning with C<^>, which denotes a Perl regex.
The caller must supply trustworthy dimension values, not untrusted tool arguments.
The former C<subject>, C<subjects>, C<origin>, C<origins>, and C<workdir>
request and saved-rule fields are unsupported.
The multibroker alias, when supplied by the child's environment, is display-only
and does not change rule matching or policy file selection.
C<paths> may contain a list of affected filenames for display in permission
prompts and for optional B<deny-only> exact-file rules. Such matching does
not restrict sandbox authority and is not a substitute for sandboxing.
Absent a C<path> matcher, the permission rule is not limited by paths.

Choice IDs identify the kind of scope, not its current matcher. Use unique
IDs within a dimension, matching C<[a-z][a-z0-9_-]*>, and reuse an ID for
the same kind of scope across requests. A rule editor preselects the last
chosen ID for each dimension, if offered, otherwise the application's
C<default> or the first choice. Saving a rule remembers choices only for
dimensions offering more than one choice, and remembers the selected
lifetime. A choice without an ID clears the remembered choice for that
dimension. These preferences never grant permission by themselves.

Returns C<{decision =E<gt> "allow", sandbox_grants =E<gt> [...]}>,
C<{decision =E<gt> "deny", sandbox_grants =E<gt> []}>, or
C<{decision =E<gt> "ask", request =E<gt> $prepared}>.
Denials can also include a saved C<message>. C<check> does not prompt or
execute the operation.

=item $offer = $permissions->offer ($prepared)

Projects the private prepared request returned by C<check> into the semantic
permission helper request. See L<AnyEvent::MCP::Permissions::Helper> for its
fields. Retain the original prepared request for C<resolve>.

=item $grant = $permissions->resolve ($request, $approval)

C<$request> is the original permission request. C<$approval> is
C<{ request =E<gt> $prepared, decision =E<gt> $decision }>, where
C<$prepared> is the request returned by C<check> and C<$decision> is the
helper's decision hash. Resolves the answer to that prepared request. Approval decisions are
C<allow-once>, C<allow-always>, C<deny-once>, and C<deny-always>.
Allow-once defaults to the requested sandbox grants and can specify a smaller
set. Allow-always may save a broader or narrower set of grants for future
invocations; the present invocation still receives no more than requested.
Persistent answers select offered scope IDs; the engine constructs the rule
and calculates expiry.
Denial decisions may include an optional human C<message>; allowed tool
results are never modified by permission prompting.

This is a trusted application interface. Do not pass unauthenticated client
metadata directly to it.

=item $grant = $permissions->require_permission ($req, { %request })

Synchronous interface used by C<< $req->require_permission >>. Returns
the granted sandbox-grant array, dies on denial, or throws a permission-needed
exception for the server to handle. The worker must enforce the returned grants;
never treat merely requested grants as sufficient.

=item $permissions->require ($req, $request, $done->($success, $grant))

Asynchronous interface. C<$grant> is the allowed sandbox-grant array or an
error. Check before starting side effects.

With a local prompt, C<$done> runs when permission is resolved. Modern
MCP prompting instead completes C<$req> with C<input_required> without
calling C<$done>; the client repeats the call with input. Original
callbacks are not retained.
Continuations are short-lived and bound to the method, parameters, and request,
and are consumed once. Approval retries retain earlier one-time grants
within the same call. Always decisions and Back use additional protected C<input_required>
rounds, capped at 32, without executing the original tool. Messages in
persistent deny rules are returned to subsequent callers, including later
sessions. Client-side elicitation is only appropriate when the connected
client is the trusted approval authority.

=item $closure = $permissions->closure ([$grant...])

Returns a hash reference whose keys contain the supplied sandbox grants
and all grants they imply. Unknown grants or malformed implication lists
die. This expands authority names; it does not grant permission.

=item $permissions->auto_rules ($rules)

Replace the ordered process-local rule chain. Parsing and validation
occur once, at installation. An empty list disables automatic rules.
With an optional true second argument, prepend the new rules before existing
process-local rules instead of replacing them.

Each rule is a pair C<[DECISION, SPEC]>. A specification consists of
comma-separated names, without whitespace. An explicit selector
C<action=>, C<tool=>, C<grants=> or C<user=> changes the axis; subsequent bare
names belong to that selector, starting with C<auto_axis> by default.

For example, with mcp-fs:

   --auto-allow workdir-write,shared-tmp
   --auto-allow 'world-write,action!=admin,vcs-publish'
   --auto-allow action=inspect,read,grants=workdir-read
   --auto-allow user=alice
   --auto-allow 'user=global:alice,action!=admin'

Tool and action names are exact, case-sensitive names, not patterns.
Use the dispatched tool name, including any multibroker prefix.
C<action!=>, C<tool!=> and C<user!=> exclude the following names, up to the next
explicit selector. Positive lists match any of their names, negative
lists exclude all of theirs, and all specified axes must match.
Repeated selectors accumulate names. Unspecified axes and C<*> match
anything; C<*> cannot be combined with named values in the same positive
selector. C<*> alone matches every permission request. Negated wildcards
and C<grants!=> are not supported.

User names match the authenticated (or trusted delegated) principal,
as shown by C<--print-urls>. C<user=alice> is shorthand for
C<user=global:alice>; use C<program:alice> or C<instance:alice> for
other scopes. Named positive and negative user selectors require an
identified user, and never match an anonymous request. C<user=*> alone
places no restriction on the user, including anonymous requests.

An allow rule with a grant list matches requests whose required grants
are contained in the closure of that list. A deny rule with a grant
list matches requests implying B<any> explicitly listed grant (unlike
a saved denial, which requires all of its grants). For example,
C<--auto-deny world-write,host-network> with mcp-fs denies either grant,
but does not deny a request merely because it needs world-read.
C<grants=> explicitly denotes the empty set: it allows only grant-free
requests and denies none. Omitting the grant selector puts no restriction
on requested grants.

First match wins. An exclusion is not a denial: nonmatching requests
continue through the remaining automatic rules, saved rules and prompting.
Only operations calling the permission engine are affected. Automatic
allowance grants exactly the requested sandbox grants; tool validation
and sandbox enforcement still apply.

The former positional C<TOOL[,ACTION[,CAPABILITY]]> syntax is incompatible
with this syntax. Convert old specifications rather than relying on
automatic detection. For example, C<*,*,workdir-write+shared-tmp> becomes
C<workdir-write,shared-tmp> in mcp-fs and C<*,read,*> becomes C<read> on
an action-default server.

=item $rules = $permissions->rules

Returns the ordered, uncompiled in-memory or file-backed rule array reference.
File-backed rules are reread, so changes apply to subsequent checks.

=item $permissions->save ($rules)

Replaces the ordered rules without semantic validation, preserving prompt
preferences and using atomic file replacement if backed by a file.

=back

=cut

package AnyEvent::MCP::Server::Permissions;

use common::sense;
use AnyEvent::MCP ();
use AnyEvent::MCP::Config ();
use AnyEvent ();
use AnyEvent::MCP::Permissions::Ask ();
use Errno qw(ENOENT);
use Scalar::Util qw(weaken);

our @ISA = qw(AnyEvent::MCP::Base);

sub new {
   my ($class, %kv) = @_;

   my $auto_rules = delete $kv{auto_rules} || [];
   my $ask = exists $kv{ask} ? $kv{ask} : $ENV{PERL_ANYEVENT_MCP_PERMISSION_ASK};
   $ask = "helper" unless defined $ask && length $ask;
   die "Invalid permission ask mode (expected helper, tty, tk, ansi, xterm-ansi, auto, mcp, or none)\n"
      unless ref $ask eq "CODE" || !ref $ask && $ask =~ /\A(?:helper|tty|tk|ansi|xterm-ansi|auto|mcp|none)\z/;

   my $self = $class->SUPER::new (sandbox_grants => {}, actions => {}, rules => [], preferences => {},
      sandbox_grant_severities => {},
      ask => $ask, timeout => 300, auto_axis => "action", %kv);
   $self->{auto_axis} =~ /\A(?:tool|action|grants)\z/
      or die "Invalid automatic permission default axis\n";

   if (!exists $kv{file} && defined $kv{name}) {
      my $name = AnyEvent::MCP::utf8enc $kv{name};
      $name =~ s/([^A-Za-z0-9_.-])/sprintf "%%%02X", ord $1/ge;
      my $dir = $ENV{XDG_CONFIG_HOME} || ($ENV{HOME} || die "HOME is not set\n") . "/.config";
      $self->{file} = "$dir/anyevent-mcp/rules/$name.ini";
   }

   $self->closure ([keys %{$self->{sandbox_grants}}]);
   ref $self->{sandbox_grant_severities} eq "HASH"
      or die "Invalid sandbox grant severities\n";
   for my $grant (keys %{$self->{sandbox_grant_severities}}) {
      my $severity = $self->{sandbox_grant_severities}{$grant};
      exists $self->{sandbox_grants}{$grant} && defined $severity && !ref $severity
         && $severity =~ /\A(?:normal|warning|danger)\z/
         or die "Invalid sandbox grant severity for '$grant'\n";
   }
   $self->_rule ($_) for @{$self->rules};
   $self->auto_rules ($auto_rules);
   $self
}

sub auto_rules {
   my ($self, $rules, $prepend) = @_;

   ref $rules eq "ARRAY" or die "Automatic permission rules must be an array\n";
   my @compiled;
   for my $entry (@$rules) {
      ref $entry eq "ARRAY" && @$entry == 2
         && defined $entry->[0] && !ref $entry->[0] && $entry->[0] =~ /\A(?:allow|deny)\z/
         && defined $entry->[1] && !ref $entry->[1]
         or die "Invalid automatic permission rule\n";
      my ($decision, $spec) = @$entry;
      my $error = "Invalid automatic permission rule '$spec'\n";
      length $spec or die $error;

      my %sets;
      my $axis = $self->{auto_axis};
      for my $value (split /,/, $spec, -1) {
         my $explicit = $value =~ s/\A(tool|action|grants|user)(!?=)//;
         if ($explicit) {
            $axis = $1 . ($2 eq "!=" ? "!" : "");
            $axis ne "grants!" or die $error;
         }

         my $set = $sets{$axis} ||= {};
         next if $explicit && $axis eq "grants" && !length $value;
         length $value && $value !~ /[\s=]/ && ($value eq "*" ? $axis !~ /!\z/ : $value !~ /\*/)
            or die $error;

         if ($axis =~ /\Auser!?\z/ && $value ne "*") {
            $value = "global:$value" unless $value =~ /:/;
            $value =~ /\A(?:global|program|instance):[A-Za-z_][A-Za-z0-9_-]*\z/
               or die $error;
         }
         die "Unknown action '$value' in automatic permission rule '$spec'\n"
            if $axis =~ /\Aaction!?\z/ && $value ne "*"
               && keys %{$self->{actions}} && !exists $self->{actions}{$value};
         $set->{$value} = 1;
      }

      for my $set (values %sets) {
         die $error if $set->{"*"} && keys %$set > 1;
      }

      my %rule = (decision => $decision, action => "^");
      for my $axis (qw(action tool user)) {
         my $pattern = "^";
         if (my $not = $sets{"$axis!"}) {
            $pattern .= "(?!(?:" . join ("|", map quotemeta $_, sort keys %$not) . ")\\z)";
         }
         if (my $yes = $sets{$axis}) {
            $pattern .= "(?:" . join ("|", map quotemeta $_, sort keys %$yes) . ")\\z"
               unless $yes->{"*"};
         }
         $rule{$axis eq "user" ? "match.user" : $axis} = $pattern if $pattern ne "^";
      }

      my $grants = $sets{grants};
      undef $grants if $grants && $grants->{"*"};

      if ($decision eq "allow") {
         push @compiled, $self->_rule ({
            %rule, "sandbox-grants" => join (",", sort keys %{$grants || $self->{sandbox_grants}}),
         });
      } elsif ($grants) {
         push @compiled, map $self->_rule ({ %rule, "sandbox-grants" => $_ }), sort keys %$grants;
      } else {
         push @compiled, $self->_rule (\%rule);
      }
   }

   push @compiled, @{$self->{auto_rules}} if $prepend;
   $self->{auto_rules} = \@compiled;
}

sub closure {
   my ($self, $sandbox_grants) = @_;

   ref $sandbox_grants eq "ARRAY"
      or die "Sandbox grants must be an array\n";

   my %set;

   my @todo = @$sandbox_grants;

   while (@todo) {
      my $capability = pop @todo;

      defined $capability && !ref $capability
         && ref $self->{sandbox_grants}{$capability} eq "ARRAY"
         or die "Unknown sandbox grant\n";

      next if $set{$capability}++;
      push @todo, @{$self->{sandbox_grants}{$capability}};
   }

   \%set
}

sub _regex {
   my ($pattern) = @_;

   defined $pattern && !ref $pattern
      or die "Permission matcher must be a string\n";

   $pattern =~ /\A\^/ ? qr/$pattern/ : qr/\A\Q$pattern\E\z/
}

sub _rule {
   my ($self, $rule) = @_;

   ref $rule eq "HASH"
      or die "Invalid permission rule\n";
   !grep !/\A(?:decision|action|tool|path|message|sandbox-grants|expires|match\.[a-z][a-z0-9_-]*)\z/, keys %$rule
      or die "Unknown permission rule field\n";

   die "Invalid permission rule expiry\n" if exists $rule->{expires}
      && (!defined $rule->{expires} || ref $rule->{expires} || $rule->{expires} !~ /\A[0-9]+\z/);

   my $decision = $rule->{decision};

   die "Invalid permission rule decision\n" unless defined $decision && $decision =~ /\A(?:allow|deny|ask)\z/;
   die "Only deny rules can have paths or messages\n"
      if $decision ne "deny" && (exists $rule->{path} || exists $rule->{message});
   die "Allow rule needs sandbox-grants\n" if $decision eq "allow" && !exists $rule->{"sandbox-grants"};

   defined $rule->{action}
      or die "Permission rule needs action\n";

   my $compiled = { decision => $decision, action => _regex ($rule->{action}) };
   $compiled->{tool} = _regex ($rule->{tool}) if exists $rule->{tool};
   if (exists $rule->{path}) {
      die "Invalid exact denial path\n" if !defined $rule->{path}
         || ref $rule->{path} || !length $rule->{path};
      $compiled->{path} = $rule->{path};
   }
   my $message = $rule->{message};
   if (defined $message) {
      die "Invalid permission message\n" if ref $message
         || length $message > 2048 || $message =~ /[\r\n]/;
      $compiled->{message} = $message;
   }

   for my $key (grep /^match\./, keys %$rule) {
      (my $name = $key) =~ s/^match\.//;
      $compiled->{matches}{$name} = _regex ($rule->{$key});
   }

   if (exists $rule->{"sandbox-grants"}) {
      die "Invalid rule sandbox-grants\n" if ref $rule->{"sandbox-grants"};
      $compiled->{sandbox_grants} = $self->closure ([length $rule->{"sandbox-grants"}
         ? split /,/, $rule->{"sandbox-grants"}, -1 : ()]);
   }

   $compiled
}

sub rules {
   my ($self) = @_;

   my ($rules) = $self->_read;
   $rules
}

sub _read {
   my ($self) = @_;

   my ($rules, $preferences) = $self->_read_rules;
   my $now = time;

   ([grep {
      die "Invalid permission rule expiry\n" if exists $_->{expires}
         && (!defined $_->{expires} || ref $_->{expires} || $_->{expires} !~ /\A[0-9]+\z/);
      !exists $_->{expires} || $_->{expires} > $now
   } @$rules], $preferences)
}

sub _read_rules {
   my ($self, $edit) = @_;

   return ($self->{rules}, $self->{preferences}) unless defined $self->{file};

   open my $fh, "<:raw", $self->{file} or do {
      return ([], {}) if $! == ENOENT;
      die "$self->{file}: $!\n";
   };

   my @rules;
   my %preferences;
   for (@{AnyEvent::MCP::Config::parse_ini (AnyEvent::MCP::file_load ($self->{file}, $fh), $self->{file})}) {
      my ($name, $kv) = @$_;
      if ($name eq "") {
         %$kv and die "$self->{file}: permission rule outside [rule]\n";
      } elsif ($name eq "rule") {
         push @rules, $kv;
      } elsif ($name eq "preferences") {
         %preferences = (%preferences, %$kv);
      } else {
         die "$self->{file}: invalid permission rule section '$name'\n";
      }
   }
   close $fh or die "$self->{file}: $!\n";

   # The standalone editor has no application-specific capability registry.
   $edit or eval { $self->_rule ($_) for @rules; 1 }
      or die "$self->{file}: $@";
   (\@rules, \%preferences)
}

sub _write {
   my ($self, $rules, $preferences) = @_;

   $preferences //= ($self->_read_rules)[1];
   unless (defined $self->{file}) {
      $self->{rules} = $rules;
      $self->{preferences} = $preferences;
      return
   }

   AnyEvent::MCP::file_save $self->{file},
      AnyEvent::MCP::Config::serialize_ini [
         (keys %$preferences ? (["preferences", $preferences]) : ()),
         map ["rule", $_], @$rules,
      ];
}

sub _lock {
   my ($self) = @_;

   defined $self->{file} ? AnyEvent::MCP::file_lock ($self->{file}) : undef
}

sub save {
   my ($self, $rules) = @_;

   my $lock = $self->_lock;
   $self->_write ($rules);
}

sub _match_rule {
   my ($rules, $request, $tool, $need, $dimensions) = @_;

   for my $rule (@$rules) {
      next unless $request->{action} =~ $rule->{action};
      next if exists $rule->{tool} && (!defined $tool || $tool !~ $rule->{tool});
      next if grep {
         !exists $dimensions->{$_} || $dimensions->{$_}{value} !~ $rule->{matches}{$_}
      } keys %{$rule->{matches} || {}};

      next if exists $rule->{path} && !(ref $request->{paths} eq "ARRAY"
         && grep defined && !ref && $_ eq $rule->{path}, @{$request->{paths}});
      # an exact-file denial applies even when a multi-path operation requests
      # additional sandbox authority for its other paths.
      next if !exists $rule->{path} && exists $rule->{sandbox_grants}
         && ($rule->{decision} eq "deny"
            ? (grep !$need->{$_}, keys %{$rule->{sandbox_grants}})
            : (grep !$rule->{sandbox_grants}{$_}, keys %$need));

      return $rule;
   }

   undef
}

sub lifetimes;

my $lifetime_max = 365 * 86400;

sub valid_lifetime {
   my ($lifetime) = @_;
   defined $lifetime && !ref $lifetime
      && ($lifetime eq "indefinite" || AnyEvent::MCP::Permissions::Ask::valid_duration ($lifetime, $lifetime_max))
}

sub check {
   my ($self, $request, $tool) = @_;

   my $need = $self->closure ($request->{sandbox_grants} // []);
   die "Permission action must be a string\n" unless defined $request->{action}
      && !ref $request->{action} && length $request->{action};
   die "Unknown permission action\n" if keys %{$self->{actions}}
      && !exists $self->{actions}{$request->{action}};
   die "Obsolete permission request scope\n"
      if grep exists $request->{$_}, qw(subject subjects origin origins workdir workdir_scope);
   my $dimensions = exists $request->{dimensions} ? $request->{dimensions} : {};
   ref $dimensions eq "HASH" or die "Invalid permission dimensions\n";
   if (exists $request->{dimension_order}) {
      my $order = $request->{dimension_order};
      ref $order eq "ARRAY" or die "Invalid permission dimension order\n";
      my %seen;
      for my $name (@$order) {
         defined $name && !ref $name && exists $dimensions->{$name} && !$seen{$name}++
            or die "Invalid permission dimension order\n";
      }
   }
   for my $name (keys %$dimensions) {
      $name =~ /\A[a-z][a-z0-9_-]*\z/ or die "Invalid permission dimension name\n";
      my $dim = $dimensions->{$name};
      ref $dim eq "HASH" && defined $dim->{value} && !ref $dim->{value} && length $dim->{value}
         && defined $dim->{label} && !ref $dim->{label} && length $dim->{label}
         && ref $dim->{choices} eq "ARRAY"
         or die "Invalid permission dimension '$name'\n";
      my %ids;
      for my $choice (@{$dim->{choices}}) {
         ref $choice eq "HASH" && defined $choice->{label} && !ref $choice->{label}
            && length $choice->{label} && defined $choice->{match}
            && $dim->{value} =~ _regex ($choice->{match})
            or die "Permission dimension scope does not match request\n";
         if (exists $choice->{id}) {
            defined $choice->{id} && !ref $choice->{id} && $choice->{id} =~ /\A[a-z][a-z0-9_-]*\z/
               && !$ids{$choice->{id}}++
               or die "Invalid or duplicate permission choice ID\n";
         }
      }
      if (exists $dim->{default}) {
         defined $dim->{default} && !ref $dim->{default}
            && (grep $_->{match} eq $dim->{default}, @{$dim->{choices}})
            or die "Permission dimension default was not offered\n";
      }
   }

   if (exists $request->{details}) {
      ref $request->{details} eq "HASH"
         or die "Permission details must be a hash\n";
      defined && !ref
         or die "Permission detail must be text\n"
         for values %{$request->{details}};
   }

   my $rule = _match_rule ($self->{auto_rules}, $request, $tool, $need, $dimensions);
   my $preferences;
   unless ($rule) {
      my $rules;
      ($rules, $preferences) = $self->_read;
      $rule = _match_rule ([map $self->_rule ($_), @$rules], $request, $tool, $need, $dimensions);
   }

   return {
      decision       => $rule->{decision},
      sandbox_grants => $rule->{decision} eq "allow" ? [@{$request->{sandbox_grants} || []}] : [],
      ($rule->{decision} eq "deny" && defined $rule->{message} ? (message => $rule->{message}) : ()),
   } if $rule && $rule->{decision} ne "ask";

   die "Permission request needs a reason\n" unless !ref $request->{reason} && $request->{reason} =~ /\S/;

   my $action_class = $request->{action};
   $action_class = "^\Q$action_class\E\\z" if $action_class =~ /\A\^/;

   my $descriptions = $self->{sandbox_grant_descriptions};
   $descriptions = $descriptions->($request) if ref $descriptions eq "CODE";
   my $implementation = $self->{sandbox_implementation};
   $implementation = $implementation->($request) if ref $implementation eq "CODE";
   die "Invalid sandbox grant descriptions\n"
      if defined $descriptions && ref $descriptions ne "HASH";

   # preferences select presentation defaults, never authorization matchers.
   my %prepared_dimensions;
   for my $name (keys %$dimensions) {
      my $dim = $dimensions->{$name};
      my $id = $preferences->{"choice.$name"};
      my @choices = @{$dim->{choices}};
      my ($index) = grep defined $id && defined $choices[$_]{id} && $choices[$_]{id} eq $id, 0 .. $#choices;
      ($index) = grep $choices[$_]{match} eq $dim->{default}, 0 .. $#choices
         if !defined $index && defined $dim->{default};
      $index //= 0 if @choices;
      $prepared_dimensions{$name} = {
         %$dim,
         (defined $index ? (default_choice => $index) : ()),
         (defined $index && defined $id && defined $choices[$index]{id} && $choices[$index]{id} eq $id
            ? (default => $choices[$index]{match}) : ()),
      };
   }
   my $lifetime = $preferences->{lifetime};

   {
      decision => "ask",
      request  => {
         %$request,
         dimensions                => \%prepared_dimensions,
         lifetime_default          => valid_lifetime ($lifetime) ? "$lifetime" : "indefinite",
         sandbox_grants             => $request->{sandbox_grants} || [],
         version                    => 1,
         name                       => $self->{name},
         program                    => $self->{program},
         tool                       => $tool // $request->{tool},
         sandbox_grant_closure      => [sort keys %$need],
         (length ($ENV{PERL_ANYEVENT_MCP_MULTIBROKER_ALIAS} // "")
            ? (multibroker_alias => $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_ALIAS}) : ()),
         action_matcher             => $action_class,
         sandbox_grant_choices      => [sort keys %{$self->{sandbox_grants}}],
         sandbox_grant_descriptions => $descriptions || {},
         sandbox_grant_severities   => $self->{sandbox_grant_severities},
         action_description         => $self->{actions}{$request->{action}},
         sandbox_implementation     => $implementation,
      }
   }
}

sub _approval_identity {
   my ($request) = @_;

   my %identity = %$request;
   delete $identity{lifetime_default};
   $identity{dimensions} = { map {
      my %dim = %{$request->{dimensions}{$_}};
      delete @dim{qw(default default_choice)};
      $_ => \%dim
   } keys %{$request->{dimensions}} };
   \%identity
}

sub lifetimes {
   (["indefinite", "Indefinite"], ["900", "15 minutes"], ["3600", "1 hour"], ["57600", "16 hours"])
}

sub _choice_id {
   $_[0][$_[1]]{id} // "#$_[1]"
}

sub _decisions {
   my ($prepared) = @_;

   (qw(allow-once deny-once),
      (grep !@{$_->{choices}}, values %{$prepared->{dimensions}}) ? () : qw(allow-always deny-always))
}

sub offer {
   my ($self, $prepared, $native) = @_;

   my @lifetimes = lifetimes;
   my $default = $prepared->{lifetime_default};
   push @lifetimes, [$default, AnyEvent::MCP::Permissions::Ask::duration_label ($default)]
      if AnyEvent::MCP::Permissions::Ask::valid_duration ($default, $lifetime_max)
         && !grep $_->[0] eq $default, @lifetimes;
   +{
      (map { $_ => $prepared->{$_} } grep exists $prepared->{$_},
         qw(version name program multibroker_alias tool action action_description reason context
            selected_workdir paths details dimension_order sandbox_grants sandbox_grant_closure
            sandbox_grant_choices sandbox_grant_descriptions sandbox_grant_severities sandbox_implementation lifetime_default)),
      ($prepared->{critical} ? (critical => \1) : ()),
      decisions => [_decisions $prepared],
      lifetimes => [map { +{ value => $_->[0], label => $_->[1] } } @lifetimes],
      lifetime_max => $lifetime_max,
      dimensions => {
         map {
            my $dim = $prepared->{dimensions}{$_};
            my $choices = $dim->{choices};
            $_ => {
               label   => $dim->{label},
               value   => $dim->{value},
               choices => [map { +{ id => _choice_id ($choices, $_), label => $choices->[$_]{label} } } 0 .. $#$choices],
               (@$choices ? (default => _choice_id ($choices, $dim->{default_choice} // 0)) : ()),
               (!$native && (grep $_->{match} eq "^", @$choices) ? (custom_regex => \1) : ()),
            }
         } keys %{$prepared->{dimensions}}
      },
   }
}

sub resolve {
   my ($self, $request, $approval, $tool, $native) = @_;

   my $lock = $self->_lock;
   my $grant = $self->check ($request, $tool);

   return $grant unless $grant->{decision} eq "ask";

   my $json = AnyEvent::MCP::json->canonical;

   # concurrent rule editors can update defaults without changing the request.
   die "Permission approval does not match request\n" unless ref $approval eq "HASH"
      && ref $approval->{request} eq "HASH"
      && $json->encode (_approval_identity ($approval->{request}))
         eq $json->encode (_approval_identity ($grant->{request}));

   my $prepared = $approval->{request};
   my $decision = $approval->{decision};

   ref $decision eq "HASH" && defined $decision->{decision} && !ref $decision->{decision}
      && (grep $_ eq $decision->{decision}, _decisions $prepared)
      or die "Invalid permission decision\n";
   !grep !/\A(?:decision|message|sandbox_grants|scopes|path|lifetime)\z/, keys %$decision
      or die "Unknown permission answer field\n";

   my $allow = $decision->{decision} =~ /\Aallow-/;
   my $persistent = $decision->{decision} =~ /-always\z/;
   my $message = $allow ? undef : $decision->{message};
   if (defined $message) {
      die "Invalid permission message\n" if ref $message || length $message > 2048 || $message =~ /[\r\n]/;
      undef $message unless $message =~ /\S/;
   }

   my $selected = $prepared->{sandbox_grants};
   my $granted = [];
   if ($allow) {
      $selected = $decision->{sandbox_grants} if exists $decision->{sandbox_grants};
      die "Permission answer needs sandbox grants\n"
         if $persistent && @{$prepared->{sandbox_grant_choices}} && !exists $decision->{sandbox_grants};

      my %choices = map { $_ => 1 } @{$prepared->{sandbox_grant_choices}};
      ref $selected eq "ARRAY" && !grep { !defined || ref || !$choices{$_} } @$selected
         or die "Unknown selected sandbox grant\n";

      my $have = $self->closure ($prepared->{sandbox_grants});
      my $give = $self->closure ($selected);
      $granted = [(grep !$give->{$_}, keys %$have)
         ? (grep $give->{$_}, sort keys %$have)
         : @{$prepared->{sandbox_grants}}];
   }

   if ($persistent) {
      my $rule = {
         decision         => $allow ? "allow" : "deny",
         action           => $prepared->{action_matcher},
         "sandbox-grants" => join (",", @$selected),
      };
      my $lifetime = exists $decision->{lifetime} ? $decision->{lifetime} : $prepared->{lifetime_default};
      valid_lifetime ($lifetime) or die "Invalid permission rule lifetime\n";
      $lifetime = "$lifetime";
      $rule->{expires} = time + $lifetime unless $lifetime eq "indefinite";

      my ($rules, $preferences) = $self->_read;
      $preferences = { %$preferences };
      my $scopes = exists $decision->{scopes} ? $decision->{scopes} : {};
      ref $scopes eq "HASH" && !grep !exists $prepared->{dimensions}{$_}, keys %$scopes
         or die "Invalid permission scopes\n";
      for my $name (keys %{$prepared->{dimensions}}) {
         my $dim = $prepared->{dimensions}{$name};
         my $choices = $dim->{choices};
         my $selected = exists $scopes->{$name} ? $scopes->{$name}
            : @$choices == 1 ? _choice_id ($choices, 0) : undef;
         my $id;
         if (ref $selected eq "HASH") {
            !$native && (grep $_->{match} eq "^", @$choices)
               && keys %$selected == 1 && defined $selected->{regex} && !ref $selected->{regex}
               && $selected->{regex} =~ /\A\^/ && $dim->{value} =~ _regex ($selected->{regex})
               or die "Invalid custom permission regex\n";
            $rule->{"match.$name"} = $selected->{regex};
         } else {
            my ($index) = grep defined $selected && !ref $selected && _choice_id ($choices, $_) eq $selected, 0 .. $#$choices;
            defined $index or die "Persistent dimension scope was not offered\n";
            $rule->{"match.$name"} = $choices->[$index]{match};
            $id = $choices->[$index]{id};
         }
         if (!$preferences->{readonly} && @$choices > 1) {
            if (defined $id) {
               $preferences->{"choice.$name"} = $id;
            } else {
               delete $preferences->{"choice.$name"};
            }
         }
      }
      if (!$allow) {
         my @paths = @{$prepared->{paths} || []};
         die "Permission answer needs denial path scope\n" if @paths && !exists $decision->{path};
         if (defined $decision->{path}) {
            !ref $decision->{path} && length $decision->{path} && (grep defined && !ref && $_ eq $decision->{path}, @paths)
               or die "Unrequested denial path\n";
            $rule->{path} = $decision->{path};
         }
         $rule->{message} = $message if defined $message;
      }

      $preferences->{lifetime} = $lifetime unless $preferences->{readonly};
      $self->_write ([@$rules, $rule], $preferences);
   }

   {
      decision       => $allow ? "allow" : "deny",
      sandbox_grants => $granted,
      (defined $message ? (message => $message) : ()),
   }
}

sub _call {
   my ($req) = @_;

   my %params = %{$req->{params}};
   delete @params{qw(inputResponses requestState _meta)};
   # _meta is per-request context, not stable operation identity: retries can
   # carry different client capabilities, progress tokens and clientInfo.
   # bind the continuation to its authenticated user as well as the call.
   AnyEvent::MCP::json->canonical->encode ([$req->{user}, $req->{protocol_version}, $req->{method}, \%params])
}

sub _user_request {
   my ($req, $request) = @_;

   my $dimensions = $request->{dimensions} || {};
   ref $dimensions eq "HASH" or die "Invalid permission dimensions\n";
   $dimensions = { %$dimensions };
   delete $dimensions->{user};

   if (defined (my $user = $req->{user})) {
      $dimensions->{user} = {
         label   => "User",
         value   => $user,
         choices => [
            { id => "exact", label => "This user: $user", match => $user },
            { id => "any", label => "All users", match => "^" },
         ],
         default => $user,
      };
   }

   +{ %$request, dimensions => $dimensions }
}

sub _remember {
   my ($self, $req, $request, $grant) = @_;

   my $key = AnyEvent::MCP::json->canonical->encode ($request);
   $req->{_permission_grants}{$key} = $grant;
}

sub denial_message {
   my ($grant) = @_;

   "Permission denied" . (defined $grant->{message} && length $grant->{message}
      ? ": $grant->{message}" : "")
}

sub _challenge {
   my ($self, $req, $request, $prepared, $grants, $stage, $rounds, $selection) = @_;

   my $offer = $self->offer ($prepared, 1);

   return $req->error ("Too many permission rounds") if $rounds > 32;

   AE::log debug => "permission elicitation: challenge created (stage $stage)";
   my $state = "ae-mcp-permission:" . unpack "H*", AnyEvent::MCP::random_bytes 32;
   $self->{pending}{$state} = {
      call      => $req->{_permission_call} || _call ($req),
      request   => $request,
      prepared  => $prepared,
      offer     => $offer,
      grants    => { %{$grants || {}} },
      stage     => $stage,
      rounds    => $rounds,
      selection => $selection || {},
   };

   weaken $self;
   $self->{pending}{$state}{timer} = AnyEvent->timer (after => $self->{timeout}, cb => sub {
      if ($self && delete $self->{pending}{$state}) {
         AE::log debug => "permission elicitation: challenge expired (stage $stage)";
      }
   });

   $req->reply ({
      resultType    => "input_required",
      requestState  => $state,
      ($stage eq "complete" ? (_meta => {
         $AnyEvent::MCP::Permissions::Ask::extension => { permission => $offer },
      }) : ()),
      inputRequests => {
         permission => {
            method => "elicitation/create",
            params => AnyEvent::MCP::Permissions::Ask::form ($offer, $stage, $selection),
         },
      },
   });
}

sub _next_stage {
   my ($decision, $stage) = @_;

   return "rule" if $stage eq "choice" && $decision->{decision} =~ /-always\z/;
   return "choice" if $stage eq "rule" && $decision->{decision} eq "back";
   undef
}

sub _resume {
   my ($self, $req) = @_;

   return if $req->{_permission_resumed}++;

   $req->{_permission_call} = _call ($req);

   my $state = $req->{params}{requestState};
   return unless defined $state && $state =~ /\Aae-mcp-permission:/;

   my $pending = delete $self->{pending}{$state};
   AE::log debug => "permission elicitation: continuation has no pending challenge"
      unless $pending;
   AE::log debug => "permission elicitation: continuation request mismatch"
      if $pending && $pending->{call} ne $req->{_permission_call};
   die "Invalid or expired permission continuation\n"
      unless $pending && $pending->{call} eq $req->{_permission_call};

   my $response = $req->{params}{inputResponses}{permission};
   my $action = ref $response eq "HASH" && !ref $response->{action}
      && ($response->{action} // "") =~ /\A(?:accept|decline|cancel)\z/
      ? $response->{action} : "invalid";
   AE::log debug => "permission elicitation: continuation received (stage $pending->{stage}, action $action)";
   my $decision = AnyEvent::MCP::Permissions::Ask::decision
      $pending->{offer}, $response, $pending->{stage}, $pending->{selection};
   if (my $next = _next_stage ($decision, $pending->{stage})) {
      $self->_challenge ($req, $pending->{request}, $pending->{prepared}, $pending->{grants},
         $next, ($pending->{rounds} || 1) + 1, { %{$pending->{selection} || {}}, %$decision });
      return
   }
   my $grant = $self->resolve ($pending->{request}, {
      request => $pending->{prepared}, decision => $decision,
   }, $req->{tool}, 1);

   die denial_message ($grant) . "\n" unless $grant->{decision} eq "allow";

   $req->{_permission_grants} = $pending->{grants};
   $self->_remember ($req, $pending->{request}, $grant->{sandbox_grants});
}

sub require_permission {
   my ($self, $req, $request) = @_;

   $request = _user_request ($req, $request);
   my $grant = $self->check ($request, $req->{tool});

   return $grant->{sandbox_grants} if $grant->{decision} eq "allow";

   if ($grant->{decision} eq "deny") {
      AE::log debug => "permission policy: denied";
      die denial_message ($grant) . "\n";
   }

   my $key = AnyEvent::MCP::json->canonical->encode ($request);

   return $req->{_permission_grants}{$key}
      if exists $req->{_permission_grants}{$key};

   die bless { request => $request }, "AnyEvent::MCP::Server::Permissions::Required";
}

sub require {
   my ($self, $req, $request, $done) = @_;

   $request = _user_request ($req, $request);
   my $grant = eval { $self->check ($request, $req->{tool}) };

   return $done->(0, "$@") if $@;

   if ($req->{_permission_resumed} && $grant->{decision} eq "ask") {
      my $key = AnyEvent::MCP::json->canonical->encode ($request);
      return $done->(1, $req->{_permission_grants}{$key})
         if exists $req->{_permission_grants}{$key};
   }

   my $state = $req->{params}{requestState};

   if (!$req->{_permission_resumed} && defined $state && $state =~ /\Aae-mcp-permission:/) {
      my $pending = delete $self->{pending}{$state};
      return $done->(0, "Invalid or expired permission continuation")
         unless $pending && $pending->{call} eq _call ($req)
            && AnyEvent::MCP::json->canonical->encode ($pending->{request}) eq AnyEvent::MCP::json->canonical->encode ($request);
      my $response = $req->{params}{inputResponses}{permission};
      my $decision = eval {
         AnyEvent::MCP::Permissions::Ask::decision
            $pending->{offer}, $response, $pending->{stage}, $pending->{selection}
      };
      return $done->(0, "$@") if $@;
      if (my $next = _next_stage ($decision, $pending->{stage})) {
         $self->_challenge ($req, $pending->{request}, $pending->{prepared}, $pending->{grants},
            $next, ($pending->{rounds} || 1) + 1, { %{$pending->{selection} || {}}, %$decision });
         return
      }
      $grant = eval { $self->resolve ($request, { request => $pending->{prepared}, decision => $decision }, $req->{tool}, 1) };
      return $done->(0, "$@") if $@;
   }

   return $done->(1, $grant->{sandbox_grants}) if $grant->{decision} eq "allow";
   if ($grant->{decision} eq "deny") {
      AE::log debug => "permission policy: denied";
      return $done->(0, denial_message ($grant));
   }

   my $prepared = $grant->{request};
   my $ask = $self->{ask};
   return $done->(0, "Permission denied") if !ref $ask && $ask eq "none";

   my $client_caps = $req->{params}{_meta}{"io.modelcontextprotocol/clientCapabilities"};
   my $mcp = $req->{protocol_version} ge "2026" && ref $client_caps eq "HASH"
      && ref $client_caps->{elicitation} eq "HASH"
      && (!keys %{$client_caps->{elicitation}} || ref $client_caps->{elicitation}{form} eq "HASH");

   if (!ref $ask && ($ask eq "mcp" || $ask eq "auto" && $mcp)) {
      return $done->(0, "MCP form elicitation is unavailable") unless $mcp;

      my $extension = $client_caps->{extensions}{$AnyEvent::MCP::Permissions::Ask::extension}
         if ref $client_caps->{extensions} eq "HASH";
      $self->_challenge ($req, $request, $prepared, $req->{_permission_grants},
         ref $extension eq "HASH" && $extension->{version} eq "1" ? "complete" : "choice", 1);
      return
   }

   weaken $self;

   my $finished;
   my $finish = sub {
      my ($success, $decision) = @_;

      return if !$self || $req->{finished};
      die "Permission prompt already finished\n" if $finished++;
      return $done->(0, $decision) unless $success;

      my $grant = eval { $self->resolve ($request, { request => $prepared, decision => $decision }, $req->{tool}) };

      return $done->(0, "$@") if $@;

      $done->($grant->{decision} eq "allow" ? (1, $grant->{sandbox_grants})
         : (0, denial_message ($grant)));
   };

   if (ref $ask eq "CODE") {
      $ask->($self->offer ($prepared), $finish);
   } else {
      die "Unknown permission asking method\n" unless $ask =~ /\A(?:auto|helper|tty|tk|ansi|xterm-ansi)\z/;

      my $job = AnyEvent::MCP::Permissions::Ask->new (
         helper => $ask =~ /\A(?:tty|tk|ansi|xterm-ansi)\z/
            ? ["anyevent-mcp-askpermission", "--$ask"] : $self->{helper},
         timeout => $self->{timeout},
      );

      my $old_cancel = $req->{on_cancel};
      $req->{on_cancel} = sub { $job->cancel; $old_cancel->(@_) if $old_cancel };
      $job->ask ($self->offer ($prepared), $finish);
   }
}

1
