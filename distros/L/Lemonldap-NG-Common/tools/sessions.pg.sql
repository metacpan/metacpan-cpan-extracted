CREATE TABLE sessions (
    id varchar(64) not null primary key,
    a_session jsonb
);

CREATE INDEX i_s__whatToTrace     ON sessions ((a_session ->> '_whatToTrace') text_pattern_ops);
CREATE INDEX i_s__session_kind    ON sessions ((a_session ->> '_session_kind'));
CREATE INDEX i_s__utime           ON sessions ((cast (a_session ->> '_utime' as bigint)));
CREATE INDEX i_s_ipAddr           ON sessions ((a_session ->> 'ipAddr') text_pattern_ops);
CREATE INDEX i_s_user             ON sessions ((a_session ->> 'user'));
CREATE INDEX i_s_mail             ON sessions ((a_session ->> 'mail'));
CREATE INDEX i_s__session_uid     ON sessions ((a_session ->> '_session_uid') text_pattern_ops);
CREATE INDEX i_s__oidc_sub        ON sessions ((a_session ->> '_oidc_sub'));
CREATE INDEX i_s__oidc_sid        ON sessions ((a_session ->> '_oidc_sid'));


CREATE TABLE psessions (
    id varchar(64) not null primary key,
    a_session jsonb
);
CREATE INDEX i_p__session_kind          ON psessions ((a_session ->> '_session_kind'));
CREATE INDEX i_p__session_uid           ON psessions ((a_session ->> '_session_uid') text_pattern_ops);
CREATE INDEX i_p__webAuthnUserHandle    ON psessions ((a_session ->> '_webAuthnUserHandle'));


CREATE TABLE samlsessions (
    id varchar(64) not null primary key,
    a_session jsonb
);
CREATE INDEX i_a__session_kind ON samlsessions ((a_session ->> '_session_kind'));
CREATE INDEX i_a__utime        ON samlsessions ((cast(a_session ->> '_utime' as bigint)));
CREATE INDEX i_a_ProxyID       ON samlsessions ((a_session ->> 'ProxyID'));
CREATE INDEX i_a__nameID       ON samlsessions ((a_session ->> '_nameID'));
CREATE INDEX i_a__assert_id    ON samlsessions ((a_session ->> '_assert_id'));
CREATE INDEX i_a__art_id       ON samlsessions ((a_session ->> '_art_id'));
CREATE INDEX i_a__saml_id      ON samlsessions ((a_session ->> '_saml_id'));

CREATE TABLE oidcsessions (
    id varchar(64) not null primary key,
    a_session jsonb
);
CREATE INDEX i_o__session_kind   ON oidcsessions ((a_session ->> '_session_kind'));
CREATE INDEX i_o__utime          ON oidcsessions ((cast(a_session ->> '_utime' as bigint )));
CREATE INDEX i_o_user_session_id ON oidcsessions ((a_session ->> 'user_session_id'));
CREATE INDEX i_o__whatToTrace   ON oidcsessions ((a_session ->> '_whatToTrace'));
CREATE INDEX i_o__type          ON oidcsessions ((a_session ->> '_type'));
CREATE INDEX i_o__session_uid   ON oidcsessions ((a_session ->> '_session_uid') text_pattern_ops);

CREATE TABLE cassessions (
    id varchar(64) not null primary key,
    a_session jsonb
);
CREATE INDEX i_c__session_kind   ON cassessions ((a_session ->> '_session_kind'));
CREATE INDEX i_c__utime          ON cassessions ((cast(a_session ->> '_utime' as bigint)));
CREATE INDEX i_c__cas_id         ON cassessions ((a_session ->> '_cas_id'));
CREATE INDEX i_c_pgtIou          ON cassessions ((a_session ->> 'pgtIou'));
CREATE INDEX i_c_auth_cas_ticket ON cassessions ((a_session ->> 'auth_cas_ticket'));
