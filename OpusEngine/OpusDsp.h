// System Sound engine: second-order filter design and processing.
// Written for System Sound. Filter shapes follow the well-known
// "Audio EQ Cookbook" formulas (Robert Bristow-Johnson).
#pragma once

#include <cstddef>

namespace opus
{
	enum class Shape
	{
		Peak,
		LowPass,
		HighPass,
		BandPass,
		LowShelf,
		HighShelf,
		Notch,
		AllPass
	};

	// How the width value of a filter is meant.
	enum class Width
	{
		Q,         // quality factor
		Slope,     // shelf slope S (1 = steepest without overshoot)
		Octaves    // bandwidth in octaves
	};

	struct FilterSpec
	{
		Shape shape = Shape::Peak;
		double frequency = 1000.0;  // Hz
		double gain = 0.0;          // dB
		double width = 0.7071067811865476;
		Width widthKind = Width::Q;
		bool cornerFrequency = false; // shelf frequency is the corner, not the midpoint
	};

	// Normalized coefficients: y = b0 x + b1 x1 + b2 x2 - a1 y1 - a2 y2
	struct Coefficients
	{
		double b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0;
	};

	bool hasGain(Shape shape);
	Coefficients design(const FilterSpec& spec, double sampleRate);
	// Magnitude response in dB of a designed section at a frequency.
	double responseDb(const Coefficients& c, double frequency, double sampleRate);

	class Section
	{
	public:
		Section() = default;
		explicit Section(const Coefficients& c) : k(c) {}

		inline double process(double x)
		{
			const double y = k.b0 * x + k.b1 * x1 + k.b2 * x2 - k.a1 * y1 - k.a2 * y2;
			x2 = x1;
			x1 = x;
			y2 = y1;
			y1 = y;
			return y;
		}

		// Drops state values too small to hear, so they never decay into
		// subnormal numbers that slow the processor down.
		inline void settle()
		{
			const double tiny = 1e-25;
			if (x1 < tiny && x1 > -tiny) x1 = 0.0;
			if (x2 < tiny && x2 > -tiny) x2 = 0.0;
			if (y1 < tiny && y1 > -tiny) y1 = 0.0;
			if (y2 < tiny && y2 > -tiny) y2 = 0.0;
		}

		// New shape, same signal memory: no click when a setting moves.
		void setCoefficients(const Coefficients& c) { k = c; }
		void reset() { x1 = x2 = y1 = y2 = 0.0; }
		const Coefficients& coefficients() const { return k; }

	private:
		Coefficients k;
		double x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;
	};
}
