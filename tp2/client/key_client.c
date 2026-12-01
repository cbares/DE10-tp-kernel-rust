// Programme client de /dev/key et de /dev/vfr : chaque appui change la couleur de l'écran.
//
//   KEY0 : couleur suivante     KEY1 : couleur précédente
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#define PIXELS (1024 * 768)

static uint32_t img[PIXELS];	// 0xRRGGBB
static const uint32_t colors[] = { 0xff0000, 0x00ff00, 0x0000ff, 0xffffff, 0x000000 };
#define COLORS (sizeof(colors) / sizeof(colors[0]))

static void die(const char *msg)
{
	perror(msg);
	exit(1);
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
	show(vfr, colors[current]);

	// TODO : répéter : lire 2 octets de /dev/key, choisir la couleur, l'afficher.
	return 0;
}
