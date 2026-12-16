package Test2::Harness::UI::Controller::Filter;
use strict;
use warnings;

our $VERSION = '0.001000';

use DBIx::QuickORM::Value qw/sql/;
use Test2::Harness::UI::Response qw/resp error/;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase;

use constant OPTION_LIMIT => 20;
use constant RECENT_RUNS  => 500;
use constant MAX_LENGTH   => 255;

# The kinds of run list filter, and the run field behind each one that filters on a field.
use constant KINDS      => qw/user project machine branch/;
use constant RUN_FIELDS => {machine => 'sys', branch => 'git'};

# How a machine or branch filter matches its text: the whole value, or its start, its end, or any part, ignoring case.
use constant MATCHES => qw/exact prefix postfix partial/;

# The run field columns a match other than exact looks at. A machine matches its full hostname or the short name shown
# for it. A branch's details column holds a shortened branch name, so a branch match looks only at raw.
use constant MATCH_COLUMNS => {machine => [qw/raw details/], branch => ['raw']};

# The raw value the SysInfo and Git plugins write when they found no hostname or branch.
use constant NO_VALUE => {machine => 'system info', branch => 'HEAD'};

# The Git plugin writes the commit's sha as the branch when it finds no branch name. Shas are not offered, so a branch
# search reads this many times the limit to fill it with names.
use constant SEARCH_READ => 3;

sub title { 'Filter' }

sub handle {
    my $self = shift;
    my ($route) = @_;

    my $kind = $route->{kind} // '';
    die error(400 => 'Unknown filter kind') unless grep { $_ eq $kind } KINDS;

    my $q = $self->{+REQUEST}->parameters->{q} // '';
    die error(400 => "'q' must be at most " . MAX_LENGTH . " characters") if length($q) > MAX_LENGTH;

    my $res = resp(200);
    $res->header('Cache-Control' => 'no-store');
    $res->content_type('application/json');
    $res->raw_body(length($q) ? $self->_search($kind, $q) : $self->_recent($kind));
    return $res;
}

# Returns a condition that matches a machine or branch against any of the texts in the $match mode (any mode but
# 'exact'), ignoring case. Each text is bound literally, so % and _ in it match only themselves.
sub match_sql {
    my $self = shift;
    my ($kind, $match, $texts) = @_;

    my ($pre, $post) = $match eq 'prefix' ? ('', '%') : $match eq 'postfix' ? ('%', '') : ('%', '%');
    my @cols = @{MATCH_COLUMNS->{$kind}};

    my (@sql, @binds);
    for my $text (@$texts) {
        my $like = $pre . $self->_escape(lc $text) . $post;
        for my $col (@cols) {
            push @sql   => "LOWER($col) LIKE ? ESCAPE '!'";
            push @binds => $like;
        }
    }

    return sql('(' . join(' OR ' => @sql) . ')', @binds);
}

# Up to 20 names or values matching $q, in order, with an exact match first so it is always offered. Names match
# anywhere, case-insensitively. Run field values match at the start.
sub _search {
    my $self = shift;
    my ($kind, $q) = @_;

    my $orm = $self->orm;

    if (my $name = RUN_FIELDS->{$kind}) {
        my $none   = NO_VALUE->{$kind};
        my $like   = sql(q{raw LIKE ? ESCAPE '!'}, $self->_escape($q) . '%');
        my $fields = {raw => 'raw', details => [max => 'details']};
        my @exact  = $q eq $none ? () : $orm->handle('run_fields')->where({name => $name, raw => $q})->group_by('raw')->fields($fields)->data_only->all;
        my @rows   = $orm->handle('run_fields')->where({name => $name, raw => {'!=' => $none}})->and($like)->group_by('raw')->fields($fields)->order_by('raw')->limit($kind eq 'branch' ? OPTION_LIMIT * SEARCH_READ : OPTION_LIMIT)->data_only->all;
        @rows = $self->_offered($kind, $self->_exact_first('raw', \@exact, \@rows));
        return [map { $self->_option($_->{raw}, $kind eq 'machine' ? $_->{details} : undef) } @rows];
    }

    # The name columns ignore case, so the exact lookup does too.
    my ($table, $field) = $kind eq 'user' ? (users => 'username') : (projects => 'name');
    my @exact = $orm->handle($table)->where({$field => $q})->fields([$field])->data_only->all;
    my @rows  = $orm->handle($table)->where(sql(qq{$field LIKE ? ESCAPE '!'}, '%' . $self->_escape($q) . '%'))->fields([$field])->order_by($field)->limit(OPTION_LIMIT)->data_only->all;
    @rows = $self->_exact_first($field, \@exact, \@rows);
    splice(@rows, OPTION_LIMIT) if @rows > OPTION_LIMIT;
    return [map { $self->_option($_->{$field}) } @rows];
}

# SQLite's LIKE has no default escape character, and MySQL would read a backslash in the ESCAPE string as an escape of
# its own, so '!' is the escape on every database.
sub _escape {
    my $self = shift;
    my ($text) = @_;
    $text =~ s/([!%_])/!$1/g;
    return $text;
}

# The exact rows, then the other rows without them.
sub _exact_first {
    my $self = shift;
    my ($key, $exact, $rows) = @_;
    my %seen = map { ($_->{$key} => 1) } @$exact;
    return (@$exact, grep { !$seen{$_->{$key}} } @$rows);
}

# The distinct names or values of the newest runs, newest first.
sub _recent {
    my $self = shift;
    my ($kind) = @_;

    my $orm  = $self->orm;
    my @runs = $orm->handle('runs')->fields([qw/run_id user_id project_id/])->order_by({-desc => 'run_ord'})->limit(RECENT_RUNS)->data_only->all;
    return [] unless @runs;

    if (my $name = RUN_FIELDS->{$kind}) {
        my %pos  = map { ($runs[$_]->{run_id} => $_) } 0 .. $#runs;
        my @rows = $orm->handle('run_fields')->where({run_id => [keys %pos], name => $name, raw => {'!=' => NO_VALUE->{$kind}}})->fields([qw/run_id raw details/])->data_only->all;

        my %seen;
        my @new = grep { defined($_->{raw}) && !$seen{$_->{raw}}++ } sort { $pos{$a->{run_id}} <=> $pos{$b->{run_id}} } @rows;
        @new = $self->_offered($kind, @new);
        return [map { $self->_option($_->{raw}, $kind eq 'machine' ? $_->{details} : undef) } @new];
    }

    my ($table, $key, $field) = $kind eq 'user' ? (users => 'user_id', 'username') : (projects => 'project_id', 'name');

    my %seen;
    my @ids = grep { !$seen{$_}++ } map { $_->{$key} } @runs;
    splice(@ids, OPTION_LIMIT) if @ids > OPTION_LIMIT;

    my %names = map { ($_->{$key} => $_->{$field}) } $orm->handle($table)->where({$key => \@ids})->fields([$key, $field])->data_only->all;
    return [map { $self->_option($names{$_}) } grep { defined $names{$_} } @ids];
}

# Up to 20 of the run field rows, leaving out a branch that is a commit sha (40 or 64 hex digits).
sub _offered {
    my $self = shift;
    my ($kind, @rows) = @_;

    @rows = grep { $_->{raw} !~ m/\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/i } @rows if $kind eq 'branch';
    splice(@rows, OPTION_LIMIT)                                               if @rows > OPTION_LIMIT;
    return @rows;
}

sub _option {
    my $self = shift;
    my ($value, $label) = @_;
    return {value => $value, label => $label // $value};
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::Filter - Suggests values for the run list filters.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. The filter bar of a run list
(L<Test2::Harness::UI::Controller::View>) asks this route for the values it
offers in each selector.

=for highlighter language=text

    GET /filter/options/machine?q=build

    [
      {"value": "build01.example.com", "label": "build01"},
      {"value": "build02.example.com", "label": "build02"}
    ]

=over 4

=item C</filter/options/:kind>

C<:kind> is C<user>, C<project>, C<machine>, or C<branch>. With C<q>, the
response lists up to 20 values that match it. Without C<q>, or with an empty
one, it lists up to 20 values seen in the newest 500 runs, newest first.

=back

=head1 NOTES

=over 4

=item 1.

Each item has the C<value> the run list filters on and the C<label> to show.
A machine's value is its full hostname and its label the short name. For the
other kinds the label is the value.

=item 2.

User names and project names match C<q> anywhere in the name, ignoring case.
Machines and branches match at the start of the value, in alphabetical
order. A name or value equal to C<q> comes first, so it is
always offered.

=item 3.

A machine is the run field C<sys> and a branch the run field C<git>. The
values those fields hold when there was no hostname (C<system info>) or no
branch (C<HEAD>) are never offered.

=item 4.

A branch that is exactly 40 or 64 hex digits is a commit sha, which the Git
plugin writes when it finds no branch name. Shas are never offered, but the
run list still filters on one given in its URL.

=item 5.

The route answers 400 for an unknown C<:kind> or a C<q> over 255 characters.

=back

=head1 SOURCE

The source code repository for Test2-Harness-UI can be found at
L<https://github.com/Test-More/Test2-Harness-UI/>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
