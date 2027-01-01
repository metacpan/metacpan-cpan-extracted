package PDL::ML::Cloud::BigQueryML;

use 5.016;
use strict;
use warnings;
use parent qw(PDL::ML::Cloud::GCP);
use Carp qw(croak);
use JSON::PP ();
use PDL::Lite;
use Scalar::Util qw(looks_like_number);

our $VERSION = '0.009';

my $BQ_LOC_RE   = qr/\A[A-Za-z0-9-]+\z/;
my $MODEL_REF_RE = qr/\A[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+){1,2}\z/;

my %NUMERIC_TYPES = map { $_ => 1 } qw(
    INT64 INTEGER FLOAT64 FLOAT NUMERIC BIGNUMERIC BOOL BOOLEAN
);

my %GET_RESULTS_PARAMS = map { $_ => 1 } qw(
    pageToken maxResults timeoutMs location
);

my %PDL_ONLY_OPTS = map { $_ => 1 } qw(
    paginate max_pages numeric_only
);

sub CLONE_SKIP { 1 }

sub _default_location { return 'US'; }

sub _service_label { return 'BigQueryML'; }

sub _validate_location {
    my ($class, $val) = @_;
    croak 'location is required' unless defined $val && length $val;
    croak "Invalid location '$val'" unless $val =~ $BQ_LOC_RE;
    return $val;
}

sub _validate_model_ref {
    my ($self, $ref) = @_;
    croak 'model_ref is required' unless defined $ref && length $ref;
    croak "Invalid model_ref '$ref'" unless $ref =~ $MODEL_REF_RE;
    return $ref;
}

sub _bq_base {
    my ($self) = @_;
    my $proj = $self->{project};
    return "https://bigquery.googleapis.com/bigquery/v2/projects/$proj";
}

sub query {
    my ($self, $sql, %opts) = @_;
    croak 'sql is required' unless defined $sql && !ref($sql) && length $sql;
    my $url = $self->_bq_base . '/queries';
    return $self->_request('POST', $url, {
        query        => $sql,
        useLegacySql => JSON::PP::false,
        location     => $self->{location},
        %opts,
    });
}

sub get_query_results {
    my ($self, $job_id, %opts) = @_;
    $self->_validate_resource_id($job_id, 'job_id');
    my @pairs;
    for my $k (sort keys %opts) {
        croak "Unknown get_query_results option '$k'"
            unless $GET_RESULTS_PARAMS{$k};
        next unless defined $opts{$k};
        push @pairs, $self->_uri_escape($k) . '=' . $self->_uri_escape($opts{$k});
    }
    my $url = $self->_bq_base . "/queries/$job_id";
    $url .= '?' . join('&', @pairs) if @pairs;
    return $self->_request('GET', $url);
}

sub query_to_pdl {
    my ($self, $sql, %opts) = @_;
    my $paginate     = delete $opts{paginate} // 0;
    my $max_pages    = exists $opts{max_pages} ? delete $opts{max_pages} : 100;
    my $numeric_only = delete $opts{numeric_only} // 0;

    croak 'max_pages must be a positive integer'
        unless defined $max_pages && !ref($max_pages) && $max_pages =~ /\A[1-9][0-9]*\z/;

    my $res = $self->query($sql, %opts);
    croak 'BigQuery job did not complete within timeout'
        unless $res->{jobComplete};

    my $fields = (ref($res->{schema}) eq 'HASH' && ref($res->{schema}{fields}) eq 'ARRAY')
        ? $res->{schema}{fields}
        : undef;
    if (!$fields) {
        return { columns => {}, schema => [], total_rows => 0 };
    }

    my %seen_col;
    for my $f (@$fields) {
        my $name = $f->{name};
        croak "Duplicate column name '$name' in BigQuery result"
            if $seen_col{$name}++;
    }

    my @rows = ref($res->{rows}) eq 'ARRAY' ? @{ $res->{rows} } : ();
    my $tok  = $res->{pageToken};

    if ($paginate && defined $tok && length $tok) {
        my $job_id = ref($res->{jobReference}) eq 'HASH' ? $res->{jobReference}{jobId} : undef;
        croak 'Missing jobReference.jobId for paginated BigQuery result'
            unless defined $job_id && length $job_id;
        my $job_loc = $res->{jobReference}{location} // $self->{location};
        my $pages = 1;
        while (defined $tok && length $tok) {
            croak "BigQuery result exceeded max_pages ($max_pages)"
                if $pages >= $max_pages;
            my $page = $self->get_query_results(
                $job_id,
                pageToken => $tok,
                location  => $job_loc,
            );
            push @rows, @{ $page->{rows} } if ref($page->{rows}) eq 'ARRAY';
            $tok = $page->{pageToken};
            $pages++;
        }
    }

    my $n = scalar @rows;
    my %cols;
    for my $col_idx (0 .. $#$fields) {
        my $field   = $fields->[$col_idx];
        my $name    = $field->{name};
        my $type    = uc($field->{type} // '');
        my $mode    = uc($field->{mode} // '');
        my $is_num  = ($mode ne 'REPEATED') && $NUMERIC_TYPES{$type};

        if ($is_num) {
            if ($n == 0) {
                $cols{$name} = PDL::double([]);
                next;
            }
            my @vals;
            my @bad_idx;
            for my $r (0 .. $n - 1) {
                my $v = $rows[$r]{f}[$col_idx]{v};
                if (!defined $v) {
                    push @vals, 0;
                    push @bad_idx, $r;
                }
                elsif ($type eq 'BOOL' || $type eq 'BOOLEAN') {
                    if (JSON::PP::is_bool($v)) {
                        push @vals, $v ? 1 : 0;
                    }
                    else {
                        push @vals, lc($v) eq 'true' ? 1 : 0;
                    }
                }
                elsif (lc($v) eq 'nan' || lc($v) eq 'infinity' || lc($v) eq '-infinity') {
                    push @vals, 0;
                    push @bad_idx, $r;
                }
                else {
                    push @vals, 0 + $v;
                }
            }
            my $pdl = PDL::double(\@vals);
            if (@bad_idx) {
                $pdl->badflag(1);
                $pdl->setbadat($_) for @bad_idx;
            }
            $cols{$name} = $pdl;
        }
        elsif (!$numeric_only) {
            my @vals = map { $_->{f}[$col_idx]{v} } @rows;
            $cols{$name} = \@vals;
        }
    }

    my %out = (
        columns    => \%cols,
        schema     => $fields,
        total_rows => $n,
    );
    $out{page_token} = $tok if !$paginate && defined $tok && length $tok;
    return \%out;
}

sub create_model {
    my ($self, $sql, %opts) = @_;
    croak 'create_model requires a CREATE MODEL SQL statement'
        unless defined $sql && !ref($sql) && $sql =~ /\bCREATE\s+(?:OR\s+REPLACE\s+)?MODEL\b/i;
    return $self->query($sql, %opts);
}

sub _check_non_pdl_opts {
    my (%opts) = @_;
    for my $k (sort keys %opts) {
        croak "Option '$k' is only valid with as_pdl => 1"
            if $PDL_ONLY_OPTS{$k};
    }
    return;
}

sub evaluate {
    my ($self, $model_ref, $input_sql, %opts) = @_;
    $self->_validate_model_ref($model_ref);
    my $as_pdl = delete $opts{as_pdl};
    my $sql = (defined $input_sql && length $input_sql)
        ? "SELECT * FROM ML.EVALUATE(MODEL `$model_ref`, ($input_sql))"
        : "SELECT * FROM ML.EVALUATE(MODEL `$model_ref`)";
    if ($as_pdl) {
        return $self->query_to_pdl($sql, %opts);
    }
    _check_non_pdl_opts(%opts);
    return $self->query($sql, %opts);
}

sub predict {
    my ($self, $model_ref, $input_sql, %opts) = @_;
    $self->_validate_model_ref($model_ref);
    croak 'input_sql is required for BigQueryML::predict'
        unless defined $input_sql && !ref($input_sql) && length $input_sql;
    my $as_pdl = delete $opts{as_pdl};
    my $sql = "SELECT * FROM ML.PREDICT(MODEL `$model_ref`, ($input_sql))";
    if ($as_pdl) {
        return $self->query_to_pdl($sql, %opts);
    }
    _check_non_pdl_opts(%opts);
    return $self->query($sql, %opts);
}

1;
__END__

=head1 NAME

PDL::ML::Cloud::BigQueryML - Optional Google Cloud BigQuery ML REST client

=head1 SYNOPSIS

    use PDL::ML::Cloud::BigQueryML;

    my $bq = PDL::ML::Cloud::BigQueryML->new(
        project      => 'my-gcp-project',
        location     => 'US',
        access_token => $token,
    );
    my $res = $bq->query_to_pdl('SELECT 1 AS n, 2.5 AS x');

=head1 DESCRIPTION

C<PDL::ML::Cloud::BigQueryML> is an optional, zero-hard-dependency REST client
for Google Cloud BigQuery and BigQuery ML (C<CREATE MODEL>, C<ML.EVALUATE>,
C<ML.PREDICT>), converting numeric query columns directly into C<PDL::double>
ndarrays.

Inherits authentication, HTTPS transport, and token redaction from
L<PDL::ML::Cloud::GCP>.

=head1 METHODS

=head2 new

=for ref

Create a BigQuery ML client for a GCP project and location (default C<'US'>).

=for usage

    my $bq = PDL::ML::Cloud::BigQueryML->new(
        project => $proj, location => 'US', access_token => $tok);

=head2 query

=for ref

Execute a Standard SQL query via BigQuery C<jobs.query>.

=for usage

    my $res = $bq->query($sql, timeoutMs => 30000);

=head2 get_query_results

=for ref

Fetch paginated results for a BigQuery job via C<jobs.getQueryResults>.

=for usage

    my $page = $bq->get_query_results($job_id, pageToken => $tok, location => 'US');

=head2 query_to_pdl

=for ref

Execute a query and convert numeric columns to 1D C<PDL::double> ndarrays.

=for usage

    my $res = $bq->query_to_pdl($sql, paginate => 1, max_pages => 10);

SQL C<NULL> values and C<FLOAT64> C<NaN>/C<Infinity>/C<-Infinity> values are
mapped to C<BAD> (setting C<badflag> only when present). Note that C<INT64>,
C<NUMERIC>, and C<BIGNUMERIC> values beyond 53-bit mantissa precision lose
precision in C<PDL::double>.

=head2 create_model

=for ref

Submit a BigQuery ML C<CREATE MODEL> statement.

=for usage

    my $res = $bq->create_model('CREATE OR REPLACE MODEL ds.m OPTIONS(...) AS ...');

Long-running C<CREATE MODEL> jobs may exceed C<jobs.query>'s default 10s
C<timeoutMs> and return C<< jobComplete => false >>.

=head2 evaluate

=for ref

Run C<ML.EVALUATE> on a BigQuery ML model.

=for usage

    my $res = $bq->evaluate('dataset.model', undef, as_pdl => 1);
    my $res = $bq->evaluate('dataset.model', 'SELECT * FROM dataset.eval_tbl');

C<$input_sql> is interpolated as raw SQL and must not be untrusted user input.

=head2 predict

=for ref

Run C<ML.PREDICT> on a BigQuery ML model.

=for usage

    my $res = $bq->predict('dataset.model', 'SELECT * FROM dataset.test_tbl', as_pdl => 1);

C<$input_sql> is interpolated as raw SQL and must not be untrusted user input.

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
