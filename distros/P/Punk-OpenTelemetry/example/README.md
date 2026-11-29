# Punk::OpenTelemetry example: an app, and something to watch it

Two servers. One is an ordinary Punk application with the plugin turned on;
the other is a collector that accepts what the exporter sends and prints it to
STDERR as a trace tree, so you can watch telemetry arrive rather than take a
vendor's word for it.

- `app.psgi` - the instrumented application
- `collector.psgi` - OTLP/HTTP in, readable spans out
- `grpc-collector.psgi` - OTLP/gRPC in, one line per call out (see
  [Over gRPC](#over-grpc))

## Run it

Two terminals, from the distribution root.

The collector, on the port the OTLP spec uses for HTTP:

```
plackup -s Hyperman -p 4318 example/collector.psgi
```

The application, pointed at it:

```
OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318 \
OTEL_EXPORTER_OTLP_PROTOCOL=http/json \
OTEL_BSP_SCHEDULE_DELAY=1000 \
  plackup -s Hyperman -p 5000 example/app.psgi
```

Then make some requests:

```
curl localhost:5000/hello/world
curl localhost:5000/work          # calls out, so you get a client span too
curl localhost:5000/slow
curl localhost:5000/boom          # dies on purpose; the span still arrives
```

Within a second or so the collector prints what it received:

```
=== punk-otel-example  instance=c89d9f58  schema=https://opentelemetry.io/schemas/1.30.0
  scope: Punk::OpenTelemetry 0.02
    GET /hello/:name             server      4.17ms  trace=0726f412 span=52eb67ff
        client.address = 127.0.0.1
        http.request.method = GET
        http.response.status_code = 200
        http.route = /hello/:name
        url.path = /hello/world
      greet                      internal    0.04ms  trace=0726f412 span=6c4d6ed5
        greeting.name = world
        * composed
```

## The three environment variables

`OTEL_EXPORTER_OTLP_PROTOCOL=http/json` is what makes the collector readable.
JSON is three to five times larger on the wire than the protobuf default, so
it is the demo's choice and not the deployment's - which is the reason the
JSON transport exists at all: you can read it in a bug report.

`OTEL_BSP_SCHEDULE_DELAY=1000` drops the batch delay to a second, so the demo
does not look broken while you wait out the five-second default.

`OTEL_EXPORTER_OTLP_ENDPOINT` is left to the environment on purpose. The
application declares its service name in code, where it belongs, and takes its
destination from the deployment, where that belongs. Point it at a real
collector or a vendor and nothing in `app.psgi` changes.

## What the application does not contain

Any export code. The plugin builds the tracer and the exporter and schedules
the drain between them; the application says `plugin 'OpenTelemetry'` and then
writes routes. That is the point of the plugin, and the part most easily got
wrong by hand - a drain on the tail of a response ships every server span one
request late, because the server span is ended by the response observer that
runs after `after_dispatch`.

## Over gRPC

Two environment variables switch the same application to OTLP/gRPC. gRPC is
HTTP/2, which the exporter negotiates only over TLS, so the collector needs a
certificate and the application has to trust it:

```
openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem \
  -days 30 -subj /CN=localhost -addext "subjectAltName=IP:127.0.0.1,DNS:localhost"

plackup -s Hyperman --http2 1 --tls_cert cert.pem --tls_key key.pem \
  -p 4317 example/grpc-collector.psgi
```

```
OTEL_EXPORTER_OTLP_ENDPOINT=https://127.0.0.1:4317 \
OTEL_EXPORTER_OTLP_PROTOCOL=grpc \
OTEL_BSP_SCHEDULE_DELAY=1000 \
SSL_CERT_FILE=cert.pem \
  plackup -s Hyperman -p 5000 example/app.psgi
```

`SSL_CERT_FILE` is OpenSSL's own variable. It makes the self-signed
certificate a trusted one, so verification stays on. A real collector behind
a real certificate needs nothing of the kind.

The payload is protobuf, which this distribution does not decode, so this
collector shows the gRPC side instead: each call, the service it reached,
and the status it got back.

```
Thu Nov 12 17:56:24 2026 TraceService    HTTP/2   1350 bytes  -> grpc-status 0 OK
Thu Nov 12 17:56:24 2026 MetricsService  HTTP/2   1169 bytes  -> grpc-status 0 OK
```

The answer is shaped the way every gRPC server shapes it: HTTP 200, with the
outcome in a `grpc-status` **trailer**, which `grpc-collector.psgi` sends
through Hyperman's `$writer->close(['grpc-status' => 0])`. Start it with
`GRPC_STATUS=14` (UNAVAILABLE) and the same batch arrives again and again,
with longer gaps each time, because the exporter read the trailer and not
the 200:

```
Thu Nov 12 17:57:25 2026 TraceService    HTTP/2    993 bytes  -> grpc-status 14 UNAVAILABLE
Thu Nov 12 17:57:25 2026 TraceService    HTTP/2    993 bytes  -> grpc-status 14 UNAVAILABLE
Thu Nov 12 17:57:26 2026 TraceService    HTTP/2    993 bytes  -> grpc-status 14 UNAVAILABLE
Thu Nov 12 17:57:28 2026 TraceService    HTTP/2    993 bytes  -> grpc-status 14 UNAVAILABLE
```

`GRPC_STATUS=3` (INVALID_ARGUMENT) is permanent. Each batch is sent once,
dropped and counted.

An `http://` endpoint with `OTEL_EXPORTER_OTLP_PROTOCOL=grpc` is refused at
boot with the reason: over plain http the connection would be HTTP/1.1,
which a gRPC server turns away. Port 4317 is gRPC and 4318 is OTLP/HTTP,
and the boot line warns when the two are swapped.

## Turning it off

```
OTEL_SDK_DISABLED=true plackup -s Hyperman -p 5000 example/app.psgi
```

No tracer, no exporter, nothing installed into the request path. The boot line
says so, which is the one thing you want to see when you have just switched
telemetry off at three in the morning and need to know whether it took.

## This is a demonstration

The collector accepts everything, stores nothing and authenticates nobody.
It exists to make the wire format visible.
