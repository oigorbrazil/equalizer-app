// Tests for the System Sound engine core (filters, configuration, processing).
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <map>
#include <string>
#include <vector>

#include "../OpusConfig.h"
#include "../OpusDsp.h"
#include "../OpusProcessor.h"

using namespace opus;

static int failures = 0;

static void check(bool condition, const char* what)
{
	if (!condition)
	{
		std::printf("FALHOU: %s\n", what);
		failures++;
	}
}

static bool near(double a, double b, double tolerance)
{
	return std::fabs(a - b) <= tolerance;
}

static FilterSpec filter(const std::string& line)
{
	FilterSpec spec;
	spec.frequency = -1.0;
	parseFilter(line, spec);
	return spec;
}

static void testDesign()
{
	const double rate = 48000.0;
	FilterSpec peak;
	peak.shape = Shape::Peak;
	peak.frequency = 1000.0;
	peak.gain = 6.0;
	peak.width = 1.41;
	const Coefficients c = design(peak, rate);
	check(near(responseDb(c, 1000.0, rate), 6.0, 1e-6), "pico tem o ganho na frequencia central");
	check(near(responseDb(c, 20.0, rate), 0.0, 0.05), "pico volta a 0 dB longe do centro");

	FilterSpec low;
	low.shape = Shape::LowPass;
	low.frequency = 2000.0;
	low.width = 0.7071067811865476;
	const Coefficients lp = design(low, rate);
	check(near(responseDb(lp, 2000.0, rate), -3.0103, 0.01), "passa-baixa Butterworth cai 3 dB no corte");
	check(near(responseDb(lp, 50.0, rate), 0.0, 0.01), "passa-baixa deixa os graves");

	FilterSpec shelf;
	shelf.shape = Shape::LowShelf;
	shelf.frequency = 100.0;
	shelf.gain = 9.0;
	shelf.width = 0.9;
	shelf.widthKind = Width::Slope;
	const Coefficients ls = design(shelf, rate);
	check(near(responseDb(ls, 10.0, rate), 9.0, 0.1), "prateleira grave chega ao ganho");
	check(near(responseDb(ls, 100.0, rate), 4.5, 0.01), "prateleira tem metade do ganho no ponto medio");
	check(near(responseDb(ls, 10000.0, rate), 0.0, 0.05), "prateleira grave nao mexe nos agudos");

	FilterSpec notch;
	notch.shape = Shape::Notch;
	notch.frequency = 60.0;
	notch.width = 30.0;
	check(responseDb(design(notch, rate), 60.0, rate) < -60.0, "rejeita-faixa zera a frequencia");

	FilterSpec all;
	all.shape = Shape::AllPass;
	all.frequency = 500.0;
	all.width = 0.7;
	check(near(responseDb(design(all, rate), 3000.0, rate), 0.0, 1e-6), "passa-tudo mantem o nivel");

	FilterSpec high = peak;
	high.frequency = 30000.0; // acima de Nyquist: deve continuar estavel
	const Coefficients h = design(high, rate);
	check(std::isfinite(h.b0) && std::fabs(h.a2) < 1.0, "frequencia acima de Nyquist fica estavel");
}

static void testParse()
{
	FilterSpec f = filter(" ON PK Fc 42 Hz Gain 20 dB Q 1.41");
	check(f.shape == Shape::Peak && near(f.frequency, 42, 1e-9) && near(f.gain, 20, 1e-9) && near(f.width, 1.41, 1e-9) && f.widthKind == Width::Q, "PK completo");

	f = filter(" ON PK Fc 1,5 Hz Gain -3,5 dB Q 0,7");
	check(near(f.frequency, 1.5, 1e-9) && near(f.gain, -3.5, 1e-9) && near(f.width, 0.7, 1e-9), "virgula decimal");

	f = filter(" ON PK Fc 1.000 Hz Gain 1 dB Q 1");
	check(near(f.frequency, 1000, 1e-9), "separador de milhar na frequencia");

	FilterSpec off;
	check(!parseFilter(" OFF PK Fc 100 Hz Gain 3 dB Q 1", off), "filtro desligado e ignorado");
	check(!parseFilter(" ON PK Fc 100 Hz Gain 3 dB", off), "PK sem Q e ignorado");
	check(!parseFilter(" ON PK Fc 100 Hz Q 1", off), "PK sem ganho e ignorado");
	check(!parseFilter(" ON XYZ Fc 100 Hz", off), "tipo desconhecido e ignorado");

	f = filter(" ON LP Fc 80 Hz");
	check(f.shape == Shape::LowPass && near(f.width, 0.7071067811865476, 1e-12), "LP sem Q usa Butterworth");
	f = filter(" ON HPQ Fc 80 Hz Q 0.5");
	check(f.shape == Shape::HighPass && near(f.width, 0.5, 1e-12), "HPQ com Q");
	f = filter(" ON LP Fc 80 Hz Gain 6 dB");
	check(f.gain == 0.0, "LP ignora ganho");
	f = filter(" ON NO Fc 50 Hz");
	check(f.shape == Shape::Notch && near(f.width, 30, 1e-12), "NO sem Q usa 30");
	f = filter(" ON BP Fc 1000 Hz BW Oct 2");
	check(f.shape == Shape::BandPass && f.widthKind == Width::Octaves && near(f.width, 2, 1e-12), "BP em oitavas");

	f = filter(" ON LS Fc 100 Hz Gain 6 dB");
	check(f.shape == Shape::LowShelf && f.widthKind == Width::Slope && near(f.width, 0.9, 1e-12) && !f.cornerFrequency, "LS padrao");
	f = filter(" ON LSC 12 dB Fc 100 Hz Gain 6 dB");
	check(f.widthKind == Width::Slope && near(f.width, 1.0, 1e-12) && !f.cornerFrequency, "LSC com inclinacao");
	f = filter(" ON HS 6dB Fc 8000 Hz Gain -4 dB");
	check(f.shape == Shape::HighShelf && near(f.width, 0.5, 1e-12) && f.cornerFrequency, "HS 6dB usa canto");
	f = filter(" ON LS Fc 100 Hz Gain 6 dB Q 0.71");
	check(f.widthKind == Width::Q && near(f.width, 0.71, 1e-12) && f.cornerFrequency, "LS com Q usa canto");
	f = filter(" ON HSC Fc 8000 Hz Gain 6 dB Q 0.71");
	check(f.widthKind == Width::Q && !f.cornerFrequency, "HSC com Q usa ponto medio");
}

static void testConfig()
{
	std::map<std::string, std::string> files;
	files["C:\\cfg\\config.txt"] = "\xEF\xBB\xBFInclude: opus.txt\r\n";
	files["C:\\cfg\\opus.txt"] =
		"Device: Realtek(R) Audio Fones de ouvido {9f7fa17c-43f3-4c3b-b632-924fdd742568}\r\n"
		"Channel: all\r\n"
		"Preamp: -6 dB\r\n"
		"Filter 1: ON PK Fc 42 Hz Gain 20 dB Q 1.41\r\n"
		"Filter 2: OFF PK Fc 100 Hz Gain 3 dB Q 1\r\n"
		"Channel: R\r\n"
		"Filter 3: ON HS Fc 8000 Hz Gain 2 dB\r\n"
		"Copy: L=R\r\n"
		"# comentario: ignorado\r\n";

	ConfigSource source;
	source.deviceString = "Fones de ouvido Realtek(R) Audio {9f7fa17c-43f3-4c3b-b632-924fdd742568}";
	source.channelNames = channelNamesForMask(0, 2);
	source.readFile = [&](const std::string& path, std::string& text) {
		auto at = files.find(path);
		if (at == files.end())
			return false;
		text = at->second;
		return true;
	};

	std::vector<ChannelPlan> plan = loadConfig(source, "C:\\cfg\\config.txt");
	check(plan.size() == 2, "dois canais");
	check(near(plan[0].preampDb, -6, 1e-12) && near(plan[1].preampDb, -6, 1e-12), "pre-amplificador nos dois canais");
	check(plan[0].filters.size() == 1 && plan[1].filters.size() == 2, "Channel: R limita o filtro ao canal direito");

	source.deviceString = "Alto-falantes Outro Dispositivo {00000000-0000-0000-0000-000000000001}";
	plan = loadConfig(source, "C:\\cfg\\config.txt");
	check(plan[0].filters.empty() && plan[0].preampDb == 0.0, "outro dispositivo nao recebe os filtros");

	check(matchDevice("Fones Realtek {abc}", "all"), "Device: all");
	check(matchDevice("Fones de ouvido Realtek Audio {AB}", "realtek fones"), "palavras em qualquer ordem e sem caixa");
	check(!matchDevice("Fones de ouvido Realtek Audio", "realtek hdmi"), "todas as palavras precisam existir");
	check(matchDevice("Fones de ouvido Realtek Audio", "hdmi; fones"), "alternativas com ponto e virgula");

	std::vector<std::string> names = channelNamesForMask(0x63F, 8);
	check(names.size() == 8 && names[3] == "LFE" && names[6] == "SL", "nomes de canais 7.1");
	source.channelNames = channelNamesForMask(0x3F, 6);
	source.deviceString = "x";
	plan = parseConfigText(source, "Channel: SL 2\nPreamp: 3 dB\n", "C:\\cfg\\opus.txt");
	check(plan[4].preampDb == 3.0 && plan[1].preampDb == 3.0 && plan[0].preampDb == 0.0, "SL usa o canal traseiro e numeros funcionam");
}

static void testProcessor()
{
	ConfigSource source;
	source.channelNames = channelNamesForMask(0, 2);
	source.deviceString = "x";
	std::vector<ChannelPlan> plan = parseConfigText(source, "Preamp: -6.0206 dB\n", "");
	Processor processor;
	processor.configure(plan, 48000.0);
	check(processor.active(), "pre-amplificador ativa o processamento");
	std::vector<float> buffer = {1.0f, -1.0f, 0.5f, 0.25f};
	processor.process(buffer.data(), 2, 2);
	check(near(buffer[0], 0.5, 1e-4) && near(buffer[1], -0.5, 1e-4) && near(buffer[3], 0.125, 1e-4), "pre-amplificador de -6 dB divide por dois");

	plan = parseConfigText(source, "Channel: R\nFilter: ON PK Fc 1000 Hz Gain 12 dB Q 2\n", "");
	processor.configure(plan, 48000.0);
	const size_t frames = 48000;
	std::vector<float> tone(frames * 2);
	for (size_t i = 0; i < frames; i++)
	{
		const float s = static_cast<float>(0.1 * std::sin(2.0 * 3.14159265358979 * 1000.0 * i / 48000.0));
		tone[i * 2] = s;
		tone[i * 2 + 1] = s;
	}
	std::vector<float> out(tone.size());
	processor.process(tone.data(), out.data(), frames, 2);
	double left = 0, right = 0;
	for (size_t i = frames / 2; i < frames; i++)
	{
		left = std::fmax(left, std::fabs(out[i * 2]));
		right = std::fmax(right, std::fabs(out[i * 2 + 1]));
	}
	check(near(left, 0.1, 1e-4), "canal esquerdo passa sem alteracao");
	check(near(20 * std::log10(right / 0.1), 12.0, 0.05), "canal direito recebe +12 dB em 1 kHz");

	std::vector<float> silence(256 * 2, 0.0f);
	for (int block = 0; block < 2000; block++)
	{
		std::fill(silence.begin(), silence.end(), 0.0f);
		processor.process(silence.data(), 256, 2);
	}
	check(silence[0] == 0.0f && silence[1] == 0.0f, "silencio continua silencio");
}

int main()
{
	testDesign();
	testParse();
	testConfig();
	testProcessor();
	if (failures == 0)
		std::printf("Todos os testes do motor passaram.\n");
	return failures == 0 ? 0 : 1;
}
