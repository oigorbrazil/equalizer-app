// System Sound engine: applies a filter plan to interleaved float audio.
#include "OpusProcessor.h"

#include <cmath>
#include <cstring>

namespace opus
{
	void Processor::configure(const std::vector<ChannelPlan>& plan, double sampleRate)
	{
		chains.assign(plan.size(), Chain());
		activeChannels = 0;
		for (size_t i = 0; i < plan.size(); i++)
		{
			Chain& chain = chains[i];
			chain.gain = std::pow(10.0, plan[i].preampDb / 20.0);
			chain.sections.reserve(plan[i].filters.size());
			for (const FilterSpec& spec : plan[i].filters)
				chain.sections.emplace_back(design(spec, sampleRate));
			chain.identity = plan[i].preampDb == 0.0 && chain.sections.empty();
			if (!chain.identity)
				activeChannels++;
		}
	}

	void Processor::process(float* frames, size_t frameCount, unsigned channelCount)
	{
		process(frames, frames, frameCount, channelCount);
	}

	void Processor::process(const float* input, float* output, size_t frameCount, unsigned channelCount)
	{
		for (unsigned ch = 0; ch < channelCount; ch++)
		{
			const float* in = input + ch;
			float* out = output + ch;
			if (ch >= chains.size() || chains[ch].identity)
			{
				if (in != out)
					for (size_t f = 0; f < frameCount; f++)
						out[f * channelCount] = in[f * channelCount];
				continue;
			}

			Chain& chain = chains[ch];
			Section* sections = chain.sections.data();
			const size_t count = chain.sections.size();
			const double gain = chain.gain;
			for (size_t f = 0; f < frameCount; f++)
			{
				double x = in[f * channelCount] * gain;
				for (size_t s = 0; s < count; s++)
					x = sections[s].process(x);
				out[f * channelCount] = static_cast<float>(x);
			}
			for (size_t s = 0; s < count; s++)
				sections[s].settle();
		}
	}
}
