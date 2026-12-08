// System Sound engine: applies a filter plan to interleaved float audio.
#pragma once

#include <cstddef>
#include <vector>

#include "OpusConfig.h"
#include "OpusDsp.h"

namespace opus
{
	class Processor
	{
	public:
		// Allocates everything; call outside the audio thread.
		void configure(const std::vector<ChannelPlan>& plan, double sampleRate);

		// Real-time safe. Channels without a plan pass through unchanged.
		void process(float* frames, size_t frameCount, unsigned channelCount);
		void process(const float* input, float* output, size_t frameCount, unsigned channelCount);

		// True when some channel changes the sound.
		bool active() const { return activeChannels > 0; }
		size_t channels() const { return chains.size(); }

	private:
		struct Chain
		{
			double gain = 1.0;
			std::vector<Section> sections;
			bool identity = true;
		};
		std::vector<Chain> chains;
		size_t activeChannels = 0;
	};
}
