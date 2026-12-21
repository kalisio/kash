{{- /*
  Trivy HTML report sorted by severity (CRITICAL first) instead of by package.
  Based on Trivy's default contrib/html.tpl, it also lists secrets (the default template does not).
  Used by kash trivy_report: trivy convert --format template --template "@templates/trivy-html.tpl"
*/ -}}
{{- $severities := list "CRITICAL" "HIGH" "MEDIUM" "LOW" "UNKNOWN" -}}
<!DOCTYPE html>
<html>
  <head>
    <meta http-equiv="Content-Type" content="text/html; charset=utf-8">
    <style>
      * { font-family: Arial, Helvetica, sans-serif; }
      h1, h2 { text-align: center; }
      table, th, td {
        border: 1px solid black;
        border-collapse: collapse;
        white-space: nowrap;
        padding: .3em;
      }
      table { margin: 0 auto 2em auto; }
      .severity { text-align: center; font-weight: bold; color: #fafafa; }
      .severity-LOW .severity { background-color: #5fbb31; }
      .severity-MEDIUM .severity { background-color: #e9c600; }
      .severity-HIGH .severity { background-color: #ff8800; }
      .severity-CRITICAL .severity { background-color: #e40000; }
      .severity-UNKNOWN .severity { background-color: #747474; }
      .severity-LOW { background-color: #5fbb3160; }
      .severity-MEDIUM { background-color: #e9c60060; }
      .severity-HIGH { background-color: #ff880060; }
      .severity-CRITICAL { background-color: #e4000060; }
      .severity-UNKNOWN { background-color: #74747460; }
      .links a, .links[data-more-links=on] a { display: block; }
      .links[data-more-links=off] a:nth-of-type(1n+5) { display: none; }
      a.toggle-more-links { cursor: pointer; }
    </style>
    <title>Trivy Report - {{ now }}</title>
    <script>
      window.onload = function() {
        document.querySelectorAll('td.links').forEach(function(linkCell) {
          var links = [].concat.apply([], linkCell.querySelectorAll('a'));
          links.forEach(function(link, idx) {
            if (links.length > 3 && 3 === idx) {
              var toggleLink = document.createElement('a');
              toggleLink.innerText = "Toggle more links";
              toggleLink.href = "#toggleMore";
              toggleLink.setAttribute("class", "toggle-more-links");
              linkCell.appendChild(toggleLink);
            }
            linkCell.appendChild(link);
          });
        });
        document.querySelectorAll('a.toggle-more-links').forEach(function(toggleLink) {
          toggleLink.onclick = function() {
            var expanded = toggleLink.parentElement.getAttribute("data-more-links");
            toggleLink.parentElement.setAttribute("data-more-links", "on" === expanded ? "off" : "on");
            return false;
          };
        });
      };
    </script>
  </head>
  <body>
    <h1>Trivy Report - {{ now }}</h1>

    {{- /* Summary: number of findings per severity */}}
    <table>
      <tr><th>Severity</th><th>Vulnerabilities</th><th>Misconfigurations</th><th>Secrets</th></tr>
      {{- range $sev := $severities }}
        {{- $nVuln := 0 }}{{- $nMisconf := 0 }}{{- $nSecret := 0 }}
        {{- range $ }}
          {{- range .Vulnerabilities }}{{ if eq .Vulnerability.Severity $sev }}{{ $nVuln = add1 $nVuln }}{{ end }}{{ end }}
          {{- range .Misconfigurations }}{{ if eq .Severity $sev }}{{ $nMisconf = add1 $nMisconf }}{{ end }}{{ end }}
          {{- range .Secrets }}{{ if eq .Severity $sev }}{{ $nSecret = add1 $nSecret }}{{ end }}{{ end }}
        {{- end }}
      <tr class="severity-{{ $sev }}">
        <td class="severity">{{ $sev }}</td>
        <td>{{ $nVuln }}</td>
        <td>{{ $nMisconf }}</td>
        <td>{{ $nSecret }}</td>
      </tr>
      {{- end }}
    </table>

    <h2>Vulnerabilities</h2>
    <table>
      <tr>
        <th>Severity</th>
        <th>Vulnerability ID</th>
        <th>Package</th>
        <th>Installed Version</th>
        <th>Fixed Version</th>
        <th>File</th>
        <th>Links</th>
      </tr>
      {{- range $sev := $severities }}
        {{- range $result := $ }}
          {{- range $result.Vulnerabilities }}
            {{- if eq .Vulnerability.Severity $sev }}
      <tr class="severity-{{ $sev }}">
        <td class="severity">{{ $sev }}</td>
        <td>{{ escapeXML .VulnerabilityID }}</td>
        <td>{{ escapeXML .PkgName }}</td>
        <td>{{ escapeXML .InstalledVersion }}</td>
        <td>{{ escapeXML .FixedVersion }}</td>
        <td>{{ escapeXML $result.Target }}</td>
        <td class="links" data-more-links="off">
          {{- range .Vulnerability.References }}
          <a href={{ escapeXML . | printf "%q" }}>{{ escapeXML . }}</a>
          {{- end }}
        </td>
      </tr>
            {{- end }}
          {{- end }}
        {{- end }}
      {{- end }}
    </table>

    <h2>Misconfigurations</h2>
    <table>
      <tr>
        <th>Severity</th>
        <th>Misconf ID</th>
        <th>Check</th>
        <th>File</th>
        <th>Message</th>
      </tr>
      {{- range $sev := $severities }}
        {{- range $result := $ }}
          {{- range $result.Misconfigurations }}
            {{- if eq .Severity $sev }}
      <tr class="severity-{{ $sev }}">
        <td class="severity">{{ $sev }}</td>
        <td>{{ escapeXML .ID }}</td>
        <td>{{ escapeXML .Title }}</td>
        <td>{{ escapeXML $result.Target }}</td>
        <td style="white-space:normal;">
          {{ escapeXML .Message }}<br>
          <a href={{ escapeXML .PrimaryURL | printf "%q" }}>{{ escapeXML .PrimaryURL }}</a>
        </td>
      </tr>
            {{- end }}
          {{- end }}
        {{- end }}
      {{- end }}
    </table>

    {{- /* Secrets: the secret value itself is never shown, only where it was found */}}
    <h2>Secrets</h2>
    <table>
      <tr>
        <th>Severity</th>
        <th>Rule ID</th>
        <th>Secret</th>
        <th>File</th>
        <th>Line</th>
      </tr>
      {{- range $sev := $severities }}
        {{- range $result := $ }}
          {{- range $result.Secrets }}
            {{- if eq .Severity $sev }}
      <tr class="severity-{{ $sev }}">
        <td class="severity">{{ $sev }}</td>
        <td>{{ escapeXML .RuleID }}</td>
        <td>{{ escapeXML .Title }}</td>
        <td>{{ escapeXML $result.Target }}</td>
        <td>{{ .StartLine }}</td>
      </tr>
            {{- end }}
          {{- end }}
        {{- end }}
      {{- end }}
    </table>
  </body>
</html>
