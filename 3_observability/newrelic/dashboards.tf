# One dashboard, four pages: SLIs/SLOs, resource utilisation, CI/CD pipelines,
# and a per-tenant drill-down. Everything is faceted or filtered by tenant.id,
# the attribute the collector stamps from namespace labels.
locals {
  tenant_filter = "tenant.id IN ({{tenant}})" # dashboard variable, multi-select
  server_spans  = "FROM Span WHERE span.kind = 'server' AND ${local.tenant_filter}"
  ci_runs       = "FROM Span WHERE service.name = 'ci-pipelines' AND cicd.pipeline.result IS NOT NULL AND ${local.tenant_filter}"
  ci_jobs       = "FROM Span WHERE service.name = 'ci-pipelines' AND name LIKE 'job %' AND ${local.tenant_filter}"
  tenant_metric = "FROM Metric WHERE ${local.tenant_filter}"
}

resource "newrelic_one_dashboard" "platform" {
  name        = "HRS platform: tenants, SLOs, pipelines"
  permissions = "public_read_only"

  variable {
    name                 = "tenant"
    title                = "Tenant"
    type                 = "nrql"
    replacement_strategy = "default"
    is_multi_selection   = true
    default_values       = ["*"]
    nrql_query {
      account_ids = [data.newrelic_account.this.account_id]
      query       = "SELECT uniques(tenant.id) FROM Metric WHERE tenant.id LIKE 'team-%' SINCE 1 day ago"
    }
  }

  # ---------------------------------------------------------------- SLIs/SLOs
  page {
    name = "SLIs / SLOs"

    widget_billboard {
      title  = "Availability (7d) vs ${var.availability_target}% target"
      row    = 1
      column = 1
      width  = 6
      height = 3
      # Plain number (not percentage()) so the thresholds compare in % units.
      nrql_query {
        query = "SELECT 100 * filter(count(*), WHERE otel.status_code != 'ERROR') / count(*) AS 'availability %' ${local.server_spans} FACET tenant.id SINCE 7 days ago"
      }
      critical = var.availability_target # warning above critical = lower values are worse
      warning  = var.availability_target + 0.2
    }

    widget_billboard {
      title  = "Error budget remaining (7d)"
      row    = 1
      column = 7
      width  = 6
      height = 3
      nrql_query {
        # 100% = no budget used, 0% = SLO breached.
        query = "SELECT 100 - (percentage(count(*), WHERE otel.status_code = 'ERROR') / ${100 - var.availability_target} * 100) AS 'budget left %' ${local.server_spans} FACET tenant.id SINCE 7 days ago"
      }
      critical = 0
      warning  = 25
    }

    widget_line {
      title  = "Error rate % per tenant"
      row    = 4
      column = 1
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT percentage(count(*), WHERE otel.status_code = 'ERROR') ${local.server_spans} FACET tenant.id TIMESERIES"
      }
    }

    widget_line {
      title  = "p95 latency (ms) per tenant, SLI threshold ${var.latency_threshold_ms} ms"
      row    = 4
      column = 7
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT percentile(duration.ms, 95) ${local.server_spans} FACET tenant.id TIMESERIES"
      }
    }

    widget_billboard {
      title  = "Fast requests (< ${var.latency_threshold_ms} ms, 7d) vs ${var.latency_target}% target"
      row    = 7
      column = 1
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT 100 * filter(count(*), WHERE duration.ms < ${var.latency_threshold_ms}) / count(*) AS 'fast %' ${local.server_spans} FACET tenant.id SINCE 7 days ago"
      }
      critical = var.latency_target # warning above critical = lower values are worse
      warning  = var.latency_target + 2
    }

    widget_line {
      title  = "Throughput (requests/min) per tenant"
      row    = 7
      column = 7
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT rate(count(*), 1 minute) ${local.server_spans} FACET tenant.id TIMESERIES"
      }
    }
  }

  # ------------------------------------------------------- Resource utilisation
  page {
    name = "Resource utilisation"

    widget_area {
      title  = "CPU (cores) per tenant"
      row    = 1
      column = 1
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT sum(k8s.pod.cpu.usage) ${local.tenant_metric} FACET tenant.id TIMESERIES"
      }
    }

    widget_area {
      title  = "Memory working set (MiB) per tenant"
      row    = 1
      column = 7
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT sum(k8s.pod.memory.working_set) / 1048576 ${local.tenant_metric} FACET tenant.id TIMESERIES"
      }
    }

    widget_table {
      title  = "CPU and memory: usage vs requests per tenant (right-sizing / chargeback)"
      row    = 4
      column = 1
      width  = 12
      height = 3
      nrql_query {
        query = "SELECT average(k8s.pod.cpu.usage) * uniqueCount(k8s.pod.name) AS 'CPU used (cores)', latest(k8s.container.cpu_request) * uniqueCount(k8s.pod.name) AS 'CPU requested (cores)', average(k8s.pod.memory.working_set) * uniqueCount(k8s.pod.name) / 1048576 AS 'Memory used (MiB)', latest(k8s.container.memory_request) * uniqueCount(k8s.pod.name) / 1048576 AS 'Memory requested (MiB)' ${local.tenant_metric} FACET tenant.id, tenant.cost_center SINCE 1 hour ago"
      }
    }

    widget_line {
      title  = "Container restarts per tenant"
      row    = 7
      column = 1
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT max(k8s.container.restarts) ${local.tenant_metric} FACET tenant.id, k8s.pod.name TIMESERIES"
      }
    }

    widget_line {
      title  = "Network I/O (bytes/s) per tenant"
      row    = 7
      column = 7
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT rate(sum(k8s.pod.network.io), 1 second) ${local.tenant_metric} FACET tenant.id TIMESERIES"
      }
    }

    widget_bar {
      title  = "Telemetry ingest per tenant (MB, 24h): observability cost chargeback"
      row    = 10
      column = 1
      width  = 4
      height = 3
      nrql_query {
        query = "SELECT bytecountestimate() / 1e6 AS 'MB' FROM Span, Log, Metric WHERE tenant.id IS NOT NULL FACET tenant.id SINCE 1 day ago"
      }
    }

    widget_table {
      title  = "Platform components (tenant.id = platform)"
      row    = 10
      column = 5
      width  = 8
      height = 3
      nrql_query {
        query = "SELECT average(k8s.pod.cpu.usage) AS 'CPU (cores)', average(k8s.pod.memory.working_set) / 1048576 AS 'Memory (MiB)' FROM Metric WHERE tenant.id = 'platform' AND k8s.pod.name IS NOT NULL FACET k8s.namespace.name, k8s.pod.name SINCE 30 minutes ago"
      }
    }
  }

  # --------------------------------------------------------- CI/CD pipelines
  page {
    name = "CI/CD pipelines"

    widget_billboard {
      title  = "Pipeline success rate (24h)"
      row    = 1
      column = 1
      width  = 4
      height = 3
      nrql_query {
        query = "SELECT 100 * filter(count(*), WHERE cicd.pipeline.result = 'success') / count(*) AS 'success %' ${local.ci_runs} FACET tenant.id SINCE 1 day ago"
      }
      critical = 80
      warning  = 90
    }

    widget_billboard {
      title  = "Deployment frequency (deploys / day)"
      row    = 1
      column = 5
      width  = 4
      height = 3
      nrql_query {
        query = "SELECT filter(count(*), WHERE pipeline.deployed IS TRUE) AS 'deploys' ${local.ci_runs} FACET tenant.id SINCE 1 day ago"
      }
    }

    widget_billboard {
      title  = "Lead time for changes (median, minutes)"
      row    = 1
      column = 9
      width  = 4
      height = 3
      nrql_query {
        query = "SELECT median(pipeline.lead_time_s) / 60 AS 'minutes' ${local.ci_runs} AND pipeline.deployed IS TRUE FACET tenant.id SINCE 1 day ago"
      }
    }

    widget_line {
      title  = "Pipeline duration p50 / p95 (minutes)"
      row    = 4
      column = 1
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT percentile(duration.ms / 60000, 50, 95) ${local.ci_runs} FACET tenant.id TIMESERIES 30 minutes SINCE 1 day ago"
      }
    }

    widget_bar {
      title  = "Average queue time per job (s): runner capacity signal"
      row    = 4
      column = 7
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT average(cicd.pipeline.task.queue_time_s) ${local.ci_jobs} FACET cicd.pipeline.task.name SINCE 1 day ago"
      }
    }

    widget_table {
      title  = "Slowest jobs (24h)"
      row    = 7
      column = 1
      width  = 12
      height = 3
      nrql_query {
        query = "SELECT count(*) AS 'runs', percentile(duration.ms, 95) / 1000 AS 'p95 s', percentage(count(*), WHERE cicd.pipeline.task.run.result = 'failure') AS 'failed %' ${local.ci_jobs} FACET tenant.id, cicd.pipeline.task.name SINCE 1 day ago LIMIT 20"
      }
    }
  }

  # ------------------------------------------------------ Tenant drill-down
  page {
    name = "Tenant drill-down"

    widget_line {
      title  = "Requests and errors per minute"
      row    = 1
      column = 1
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT rate(count(*), 1 minute) AS 'requests', rate(filter(count(*), WHERE otel.status_code = 'ERROR'), 1 minute) AS 'errors' ${local.server_spans} TIMESERIES"
      }
    }

    widget_line {
      title  = "CPU (cores) and memory (MiB) per pod"
      row    = 1
      column = 7
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT average(k8s.pod.cpu.usage) AS 'cpu', average(k8s.pod.memory.working_set) / 1048576 AS 'memory MiB' ${local.tenant_metric} FACET k8s.pod.name TIMESERIES"
      }
    }

    widget_table {
      title  = "Top error logs"
      row    = 4
      column = 1
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT count(*) FROM Log WHERE severity.text = 'ERROR' AND ${local.tenant_filter} FACET service.name, message SINCE 1 hour ago LIMIT 10"
      }
    }

    widget_table {
      title  = "Kubernetes events (warnings)"
      row    = 4
      column = 7
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT latest(message), count(*) FROM Log WHERE k8s.event.reason IS NOT NULL AND severity.text = 'Warning' AND ${local.tenant_filter} FACET k8s.namespace.name, k8s.event.reason SINCE 1 day ago LIMIT 20"
      }
    }

    widget_table {
      title  = "Slow requests (> ${var.latency_threshold_ms} ms): open the trace.id to see where time went"
      row    = 7
      column = 1
      width  = 12
      height = 3
      nrql_query {
        query = "SELECT trace.id, service.name, k8s.pod.name, duration.ms, otel.status_code ${local.server_spans} AND duration.ms > ${var.latency_threshold_ms} SINCE 30 minutes ago LIMIT 20"
      }
    }
  }
}
