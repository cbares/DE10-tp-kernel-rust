// Programme client de /dev/key et de /dev/vfr : chaque appui change la couleur de l'écran.
//
//   KEY0 : couleur suivante     KEY1 : couleur précédente
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

static uint32_t width, height;	// en pixels
static size_t img_size;		// en octets
static uint32_t *img;		// 0xRRGGBB
static const uint32_t colors[] = { 0xff0000, 0x00ff00, 0x0000ff, 0xffffff, 0x000000 };
#define COLORS (sizeof(colors) / sizeof(colors[0]))

static void die(const char *msg)
{
	perror(msg);
	exit(1);
}

// Lit une propriété entière du Frame Reader dans le device tree (grand-boutiste).
static uint32_t read_dt(const char *name)
{
	char path[128];
	uint8_t b[4];
	FILE *f;

	snprintf(path, sizeof(path), "/sys/bus/platform/devices/ff231000.display/of_node/%s", name);
	f = fopen(path, "rb");
	if (!f || fread(b, 1, sizeof(b), f) != sizeof(b))
		die(path);
	fclose(f);
	return (uint32_t)b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3];
}

// Taille de l'écran (1024x768 ou 800x480), et mémoire pour une image.
static void alloc_image(void)
{
	width = read_dt("max-width");
	height = read_dt("max-height");
	img_size = (size_t)width * height * 4;
	img = calloc(1, img_size);
	if (!img)
		die("calloc");
}

// Remplit l'écran d'une couleur.
static void show(int vfr, uint32_t color)
{
	// TODO : remplir img, puis l'envoyer comme dans vfr_client.
	(void)vfr;
	img[0] = color;
}

int main(void)
{
	int key = open("/dev/key", O_RDONLY);
	int vfr = open("/dev/vfr", O_WRONLY);
	size_t current = 0;

	if (key < 0)
		die("/dev/key");
	if (vfr < 0)
		die("/dev/vfr");
	alloc_image();
	show(vfr, colors[current]);

	// TODO : répéter : lire 2 octets de /dev/key, choisir la couleur, l'afficher.
	return 0;
}
