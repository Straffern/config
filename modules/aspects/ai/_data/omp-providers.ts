import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";
import providers from "./providers.json";

// Every provider shares one gateway: `ownedBy` selects its models there, and `prefix` is what the gateway
// expects before their names. Models are listed without the prefix, so it goes back on in each request.
type Provider = {
  api: "anthropic-messages" | "openai-completions";
  baseUrl: string;
  modelsUrl: string;
  apiKeyFile: string;
  ownedBy: string;
  prefix: string;
};

const byId: Record<string, Provider | undefined> = providers as Record<string, Provider>;

async function listModels(p: Provider) {
  const key = (await Bun.file(p.apiKeyFile).text()).trim();
  const response = await fetch(p.modelsUrl, { headers: { Authorization: `Bearer ${key}` } });
  if (!response.ok) throw new Error(`${p.modelsUrl}: HTTP ${response.status}`);
  const { data } = (await response.json()) as { data: { id: string; owned_by: string }[] };
  // omp fills in the limits, inputs and thinking of the models it knows.
  return data
    .filter((m) => m.owned_by === p.ownedBy && m.id.startsWith(p.prefix))
    .map((m) => ({ id: m.id.slice(p.prefix.length), name: m.id.slice(p.prefix.length) }));
}

export default function (pi: ExtensionAPI) {
  for (const [id, p] of Object.entries(byId)) {
    if (!p) continue;
    pi.registerProvider(id, {
      baseUrl: p.baseUrl,
      api: p.api,
      apiKey: `!cat ${p.apiKeyFile}`,
      ...(p.api === "openai-completions" && { compat: { supportsStore: false, supportsDeveloperRole: false } }),
      fetchDynamicModels: () => listModels(p),
    } as unknown as Parameters<ExtensionAPI["registerProvider"]>[1]);
  }

  pi.on("before_provider_request", (event, ctx) => {
    const prefix = byId[ctx.model?.provider ?? ""]?.prefix;
    const payload = event.payload as { model?: string };
    if (!prefix || !payload.model || payload.model.startsWith(prefix)) return;
    return { ...payload, model: prefix + payload.model };
  });
}
