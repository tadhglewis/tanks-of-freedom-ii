// The build packs index.pck, which is over 200 MB, to less than half. This unpacks it while it downloads.
{
	const get = window.fetch;
	window.fetch = async (file, ...rest) => {
		if (file !== 'index.pck') return get(file, ...rest);
		const packed = await get('index.pck.gz', ...rest);
		return packed.ok ? new Response(packed.body.pipeThrough(new DecompressionStream('gzip'))) : packed;
	};
}
