import fs from 'node:fs'
import path from 'node:path'

const [seedSqlPath, mcMetaSeedSqlPath, outPath, apiUrl = 'http://127.0.0.1:8000/v2/'] =
	process.argv.slice(2)

if (!seedSqlPath || !mcMetaSeedSqlPath || !outPath) {
	console.error(
		'Usage: node generate-state.mjs <labrinth-seed.sql> <mc-meta-seed.sql> <out.json> [apiUrl]',
	)
	process.exit(1)
}

function unescapeCopyField(value) {
	return value
		.replace(/\\n/g, '\n')
		.replace(/\\t/g, '\t')
		.replace(/\\r/g, '\r')
		.replace(/\\\\/g, '\\')
}

function extractCopyBlock(sql, tablePattern) {
	const regex = new RegExp(`COPY ${tablePattern}[^\\n]*FROM stdin;\\n([\\s\\S]*?)\\n\\\\\\.`, 'm')
	const match = sql.match(regex)
	if (!match) return []
	return match[1]
		.split('\n')
		.filter((line) => line.length > 0)
		.map((line) => line.split('\t').map(unescapeCopyField))
}

const seedSql = fs.readFileSync(seedSqlPath, 'utf8')
const mcMetaSql = fs.readFileSync(mcMetaSeedSqlPath, 'utf8')

// Project type IDs used in labrinth-seed-data COPY public.categories
const categoryProjectTypes = {
	'1': 'mod',
	'2': 'modpack',
	'3': 'resourcepack',
	'4': 'shader',
	'5': 'plugin',
	'6': 'datapack',
}

// Project type IDs used in labrinth-seed-data COPY public.loaders_project_types
const loaderProjectTypes = {
	'1': 'mod',
	'2': 'modpack',
	'3': 'plugin',
	'4': 'datapack',
	'5': 'resourcepack',
	'6': 'shader',
}

const categories = extractCopyBlock(seedSql, 'public\\.categories').map(
	([_id, name, projectTypeId, icon, header]) => ({
		icon,
		name,
		project_type: categoryProjectTypes[projectTypeId] ?? 'mod',
		header,
	}),
)

const loaderSupportedTypes = new Map()
for (const [loaderId, projectTypeId] of extractCopyBlock(
	seedSql,
	'public\\.loaders_project_types',
)) {
	const list = loaderSupportedTypes.get(loaderId) ?? []
	const projectType = loaderProjectTypes[projectTypeId]
	if (projectType && !list.includes(projectType)) {
		list.push(projectType)
	}
	loaderSupportedTypes.set(loaderId, list)
}

const loaders = extractCopyBlock(seedSql, 'public\\.loaders').map(([id, name, icon]) => ({
	icon,
	name,
	supported_project_types: loaderSupportedTypes.get(id) ?? [],
}))

const gameVersions = []
const versionRowRegex = /\('([^']+)',\s*'([^']+)',\s*'([^']+)'\)/g
for (const match of mcMetaSql.matchAll(versionRowRegex)) {
	const [, version, versionType, date] = match
	gameVersions.push({
		version,
		version_type: versionType,
		date,
		major: versionType === 'release',
	})
}
gameVersions.sort((a, b) => Date.parse(b.date) - Date.parse(a.date))

const state = {
	lastGenerated: new Date().toISOString(),
	apiUrl,
	categories,
	loaders,
	gameVersions,
	donationPlatforms: [
		{ short: 'patreon', name: 'Patreon' },
		{ short: 'bmac', name: 'Buy Me a Coffee' },
		{ short: 'paypal', name: 'PayPal' },
		{ short: 'github', name: 'GitHub Sponsors' },
		{ short: 'ko-fi', name: 'Ko-fi' },
		{ short: 'other', name: 'Other' },
	],
	reportTypes: [
		'spam',
		'copyright',
		'inappropriate',
		'malicious',
		'name-squatting',
		'poor-description',
		'invalid-metadata',
		'other',
	],
	homePageProjects: [],
	homePageSearch: {
		hits: [],
		offset: 0,
		limit: 3,
		total_hits: 0,
	},
	homePageNotifs: [],
	prideProjectIds: [],
	products: [],
	muralBankDetails: {},
	tremendousIdMap: {},
	countries: [],
	subdivisions: {},
	taxComplianceThresholds: {},
	errors: [],
}

fs.mkdirSync(path.dirname(outPath), { recursive: true })
fs.writeFileSync(outPath, JSON.stringify(state))
console.log(
	`Generated offline state.json (${categories.length} categories, ${loaders.length} loaders, ${gameVersions.length} game versions)`,
)
