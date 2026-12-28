obj-m := snd-q6apm.o q6apm-dai.o
snd-q6apm-y := q6apm.o audioreach.o topology.o skt_stereo.o aw_pair.o aw_bank.o
ccflags-y += -I$(src) -I$(srctree)/sound/soc/codecs
SP_INPUTS ?= $(src)
asflags-y += -Wa,-I$(SP_INPUTS)
$(obj)/aw_bank.o: $(SP_INPUTS)/sp-bank.bin $(SP_INPUTS)/sp-re.bin
