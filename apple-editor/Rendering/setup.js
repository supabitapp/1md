window.MathJax = {
  startup: { typeset: false },
  svg: { fontCache: "none" },
  tex: { packages: { "[-]": ["require", "autoload", "html"] } }
};

async function illustration(kind, source, width, dark) {
  const target = document.querySelector("#result");
  const ink = dark ? "#ededed" : "#444444";
  target.style.width = width + "px";
  target.style.color = ink;
  target.replaceChildren();
  if (kind === "diagram") {
    mermaid.initialize({
      startOnLoad: false,
      securityLevel: "strict",
      theme: "base",
      themeVariables: {
        darkMode: dark, fontFamily: "system-ui, sans-serif", fontSize: "14px",
        primaryColor: dark ? "#2e2f30" : "#f3f5f7",
        primaryBorderColor: dark ? "#525354" : "#d9d9d9",
        primaryTextColor: ink, lineColor: dark ? "#a2a3a4" : "#888888"
      },
      htmlLabels: false,
      flowchart: { htmlLabels: false }
    });
    const { svg } = await mermaid.render("drawing", source);
    target.innerHTML = svg;
  } else {
    await MathJax.startup.promise;
    target.appendChild(await MathJax.tex2svgPromise(source, { display: kind === "block" }));
  }
  const svg = target.querySelector("svg");
  if (!svg) throw Error("No drawing");
  const box = svg.getBoundingClientRect();
  if (!box.width || !box.height) throw Error("Empty drawing");
  const scale = Math.min(kind === "diagram" ? 1 : 0.9, width / box.width, 1600 / box.height);
  svg.style.maxWidth = "none";
  svg.setAttribute("width", box.width * scale);
  svg.setAttribute("height", box.height * scale);
  svg.setAttribute("color", ink);
  svg.setAttribute("xmlns", "http://www.w3.org/2000/svg");
  const w = Math.max(1, Math.ceil(box.width * scale));
  const h = Math.max(1, Math.ceil(box.height * scale));
  const xml = new XMLSerializer().serializeToString(svg);
  const image = new Image();
  image.src = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(xml);
  await image.decode();
  const canvas = document.createElement("canvas");
  canvas.width = w * 2;
  canvas.height = h * 2;
  canvas.getContext("2d").drawImage(image, 0, 0, canvas.width, canvas.height);
  return { png: canvas.toDataURL("image/png").split(",")[1], width: w, height: h };
}
