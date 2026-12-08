// Guided-generation schemas of the original (LLM/GenerableTypes.swift) as JSON Schema for
// llama.cpp's grammar-constrained decoding, and the eight tools of AppleFMEngine.swift.
// Property order matters: `reply` streams first so speech can start before the rest is generated.

export interface ToolSpec {
  name: string;
  description: string;
  parameters: { name: string; description: string; type: 'string' | 'integer' }[];
}

/** The tools exposed to the model, with the original names, descriptions and arguments. */
export const TOOLS: ToolSpec[] = [
  {
    name: 'run_command',
    description: "Run any built-in Kyora function from a short command phrase in the user's language, e.g. 'make three red cubes', 'open the 3D space', 'play jazz', 'turn on the flashlight', 'open KakaoTalk', 'set a timer for 5 minutes', 'make a pixel art video of a cat chasing a butterfly', '배경화면으로 저장해'.",
    parameters: [{ name: 'command', description: 'One short imperative command phrase', type: 'string' }],
  },
  {
    name: 'web_search',
    description: 'Search the web and return the top results (title, link, snippet).',
    parameters: [{ name: 'query', description: 'Search query', type: 'string' }],
  },
  {
    name: 'read_page',
    description: "Open a web page (or the page currently shown in Kyora's browser when url is 'current') and return its readable text.",
    parameters: [{ name: 'url', description: "Absolute URL, or 'current'", type: 'string' }],
  },
  {
    name: 'calendar',
    description: 'List upcoming calendar events or create an event. Dates use ISO 8601 like 2026-11-21T15:00.',
    parameters: [
      { name: 'action', description: "'list' or 'create'", type: 'string' },
      { name: 'title', description: 'Event title when creating; otherwise empty', type: 'string' },
      { name: 'start', description: 'Start date-time (ISO 8601) when creating; otherwise empty', type: 'string' },
      { name: 'minutes', description: 'Duration in minutes when creating', type: 'integer' },
    ],
  },
  {
    name: 'reminders',
    description: 'List open reminders or add a reminder with an optional due date (ISO 8601).',
    parameters: [
      { name: 'action', description: "'list' or 'add'", type: 'string' },
      { name: 'title', description: 'Reminder text when adding; otherwise empty', type: 'string' },
      { name: 'due', description: 'Due date-time (ISO 8601) or empty', type: 'string' },
    ],
  },
  {
    name: 'contacts',
    description: "Look up a person in the user's contacts and return their phone numbers and e-mail addresses.",
    parameters: [{ name: 'name', description: 'Name to look up', type: 'string' }],
  },
  {
    name: 'memory',
    description: 'Remember a fact about the user for later, or recall stored memories relevant to a query.',
    parameters: [
      { name: 'action', description: "'remember' or 'recall'", type: 'string' },
      { name: 'text', description: 'The fact to remember, or the recall query', type: 'string' },
    ],
  },
  {
    name: 'files',
    description: "List, read or write text files in Kyora's Files folder (Documents › Kyora › Files).",
    parameters: [
      { name: 'action', description: "'list', 'read' or 'write'", type: 'string' },
      { name: 'filename', description: 'File name (e.g. notes.txt); empty for list', type: 'string' },
      { name: 'content', description: 'Text content when writing; otherwise empty', type: 'string' },
    ],
  },
];

/** Without tools the original still offers run_command (AppleFMEngine.tools(false)). */
export function toolsFor(withTools: boolean): ToolSpec[] {
  return withTools ? TOOLS : TOOLS.filter((t) => t.name === 'run_command');
}

const REPLY_FIELDS: { name: string; description: string }[] = [
  { name: 'reply', description: "The spoken reply to the user in the user's language: natural, formal, courteous, concise. No markdown." },
  { name: 'errorExplanation', description: 'If a task failed or could not be done, a plain explanation of the cause; otherwise an empty string.' },
  { name: 'processExplanation', description: 'If any task or tool was used, how it was carried out step by step and whether it succeeded; otherwise an empty string.' },
  { name: 'options', description: "Up to three short follow-up commands the user could say next to adjust or continue, in the user's language." },
  { name: 'recommendation', description: 'One helpful recommendation or proposal related to those options, or an empty string.' },
];

function toolCallSchema(tools: ToolSpec[]) {
  return {
    anyOf: tools.map((t) => ({
      type: 'object',
      properties: {
        name: { const: t.name },
        arguments: {
          type: 'object',
          properties: Object.fromEntries(t.parameters.map((p) => [p.name, { type: p.type }])),
          required: t.parameters.map((p) => p.name),
          additionalProperties: false,
        },
      },
      required: ['name', 'arguments'],
      additionalProperties: false,
    })),
  };
}

/** GeneratedReply, preceded by the tool calls of this step (an empty list when answering). */
export function replySchema(tools: ToolSpec[] | null) {
  const properties: Record<string, unknown> = {};
  const required: string[] = [];
  if (tools && tools.length) {
    properties.toolCalls = { type: 'array', items: toolCallSchema(tools), maxItems: 3 };
    required.push('toolCalls');
  }
  properties.reply = { type: 'string' };
  properties.errorExplanation = { type: 'string' };
  properties.processExplanation = { type: 'string' };
  properties.options = { type: 'array', items: { type: 'string' }, maxItems: 3 };
  properties.recommendation = { type: 'string' };
  required.push('reply', 'errorExplanation', 'processExplanation', 'options', 'recommendation');
  return { type: 'object', properties, required, additionalProperties: false };
}

/** What FoundationModels tells the model about tools and the reply fields, as plain text. */
export function replyInstructions(tools: ToolSpec[] | null): string {
  const lines: string[] = [];
  if (tools && tools.length) {
    lines.push('Tools (call them by listing calls in "toolCalls"; their results are sent back to you, then answer with "toolCalls": []):');
    for (const t of tools) {
      const args = t.parameters.map((p) => `${p.name}: ${p.description}`).join('; ');
      lines.push(`- ${t.name}(${args}): ${t.description}`);
    }
    lines.push('');
  }
  lines.push('Respond with one JSON object with these fields, in this order:');
  if (tools && tools.length) lines.push('- toolCalls: the tool calls to make now, or [] when you are ready to answer.');
  for (const f of REPLY_FIELDS) lines.push(`- ${f.name}: ${f.description}`);
  return lines.join('\n');
}

// 3D design (GeneratedModelSpec / GeneratedPart) ------------------------------------------------------

const PART_FIELDS: [string, string, 'string' | 'number' | 'integer'][] = [
  ['name', 'What the part is: body, wheel, window, leg, roof, door, light…', 'string'],
  ['shape', 'cube, roundedCube, sphere, hemisphere, cylinder, halfCylinder, tube, cone, frustum, torus, capsule, pyramid, wedge, prism, plane, cup, bowl, bottle, vase or ogive', 'string'],
  ['x', 'Centre x in metres (right)', 'number'],
  ['y', 'Centre y in metres (up; floor is 0)', 'number'],
  ['z', 'Centre z in metres (toward the viewer)', 'number'],
  ['width', 'Full size along x in metres', 'number'],
  ['height', 'Full size along y in metres', 'number'],
  ['depth', 'Full size along z in metres', 'number'],
  ['rx', 'Rotation about x in degrees', 'number'],
  ['ry', 'Rotation about y in degrees', 'number'],
  ['rz', 'Rotation about z in degrees', 'number'],
  ['color', 'Colour name', 'string'],
  ['material', 'paint, plastic, metal, chrome, glass, rubber, wood, stone, fabric or emissive', 'string'],
  ['mirror', '1 to also place a mirrored copy at -x, else 0', 'integer'],
  ['radial', 'Copies around the vertical axis (1 = just this part)', 'integer'],
];

export const modelSpecSchema = {
  type: 'object',
  properties: {
    name: { type: 'string' },
    parts: {
      type: 'array',
      maxItems: 24,
      items: {
        type: 'object',
        properties: Object.fromEntries(PART_FIELDS.map(([n, , t]) => [n, { type: t }])),
        required: PART_FIELDS.map(([n]) => n),
        additionalProperties: false,
      },
    },
  },
  required: ['name', 'parts'],
  additionalProperties: false,
};

export function modelSpecInstructions(): string {
  return [
    'Respond with one JSON object:',
    '- name: Short name of the object',
    '- parts: Parts that together form a recognisable, well-proportioned model with every requested detail (at most 24). Each part:',
    ...PART_FIELDS.map(([n, d]) => `  - ${n}: ${d}`),
  ].join('\n');
}

// Coding (GeneratedCodePlan / GeneratedCodeEdit) ---------------------------------------------------------

export const codePlanSchema = {
  type: 'object',
  properties: {
    summary: { type: 'string' },
    edits: {
      type: 'array',
      maxItems: 8,
      items: {
        type: 'object',
        properties: { path: { type: 'string' }, action: { type: 'string' }, search: { type: 'string' }, replacement: { type: 'string' } },
        required: ['path', 'action', 'search', 'replacement'],
        additionalProperties: false,
      },
    },
  },
  required: ['summary', 'edits'],
  additionalProperties: false,
};

export function codePlanInstructions(): string {
  return [
    'Respond with one JSON object:',
    "- summary: One or two sentences: what you changed and why, in the user's language.",
    '- edits: The file changes that do exactly what was asked and leave the product fully working (at most 8). Each edit:',
    '  - path: File path in the project, starting with /, e.g. /index.html',
    '  - action: create (new file), replace (rewrite a small file completely), patch (change part of a file), or delete',
    '  - search: For patch only: a few lines copied exactly from the current file, to be replaced. Empty otherwise.',
    '  - replacement: For patch: the new lines. For create or replace: the complete file content. Empty for delete.',
  ].join('\n');
}
