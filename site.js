async function showRelease() {
  const release = await window.CaelestiaDownloads?.current();
  if (!release) return;
  const link = document.querySelector("[data-release-download]");
  link.href = release.url;
  link.textContent = `Download ${release.version} for Windows x64`;
  document.querySelector("[data-release-notes]").href = release.notes;
  document.querySelector("[data-release-digest]").textContent = release.sha256;
  document.querySelector("[data-release-info]").hidden = false;
}
showRelease();

const metrics = document.createElement("script");
metrics.src = "status-data.js?t=" + Math.floor(Date.now() / 600000);
metrics.onload = () => {
  const project = window.__STATUS?.project;
  if (!project?.code || !Number.isFinite(project.pullRequests)) return;
  const date = new Date(project.asOf).toLocaleDateString("en-US", {
    timeZone: "America/Detroit", dateStyle: "medium"
  });
  document.querySelector("#build").textContent =
    `${project.code.commits.toLocaleString()} commits across local histories · ${project.pullRequests} public pull requests · ${date}`;
};
document.head.append(metrics);
